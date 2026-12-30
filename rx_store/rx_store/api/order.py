import json
import re

import frappe
from frappe import _
from frappe.rate_limiter import rate_limit
from frappe.utils import add_days, cint, flt, getdate, nowdate

from rx_store import catalog, orders, payments, returns, rewards
from rx_store.api.account import own_address
from rx_store.auth import current_customer, system_user


def _service(pincode: str | None) -> dict | None:
	"""Delivery terms for a PIN code, or None when it is not served."""
	if not pincode:
		return None
	row = frappe.db.get_value(
		"Rx Serviceable Pincode", pincode, ["enabled", "delivery_days", "cod_available"], as_dict=True
	)
	if row:
		return {"days": row.delivery_days, "cod": bool(row.cod_available)} if row.enabled else None
	s = catalog.settings()
	return {"days": s.default_delivery_days, "cod": True} if s.deliver_to_all_pincodes else None


def _build_quote(
	items, pincode: str | None, customer: str | None = None, coupon: str | None = None, use_wallet=False, lock=False
) -> dict:
	items = json.loads(items) if isinstance(items, str) else items
	wanted: dict[str, int] = {}
	for d in (items or [])[:50]:
		wanted[str(d.get("item_code"))] = wanted.get(str(d.get("item_code")), 0) + max(cint(d.get("qty")), 0)

	s = catalog.settings()
	most = cint(s.max_packs_per_item) or 20
	lines, problems = [], []
	for code, qty in wanted.items():
		if not qty:
			continue
		p = catalog.get_product(code)
		if not p:
			problems.append(_("{0} is no longer available.").format(code))
			continue
		available = cint(catalog.sellable_qty(code))
		problem = ""
		if available < 1:
			problem = _("Out of stock")
		elif qty > available:
			problem = _("Only {0} left").format(available)
		elif qty > most:
			problem = _("At most {0} packs per order").format(most)
		if problem:
			problems.append(f"{p['name']}: {problem}")
		best = (catalog.get_substitutes(p) or [None])[0]
		lines.append({**p, "qty": qty, "amount": flt(p["price"] * qty, 2), "problem": problem, "best_substitute": best})

	subtotal = flt(sum(x["amount"] for x in lines), 2)
	mrp = flt(sum(x["mrp"] * x["qty"] for x in lines), 2)
	free = flt(s.free_delivery_above) and subtotal >= flt(s.free_delivery_above)
	fee = 0 if free or not lines else flt(s.delivery_fee)
	coupon = (coupon or "").strip().upper()
	coupon_off, coupon_error = (
		rewards.coupon_discount(coupon, subtotal, customer, lock) if coupon and lines else (0, "")
	)
	wallet = rewards.usable_credit(customer, subtotal - coupon_off) if customer and use_wallet and lines else 0
	service = _service(pincode)
	if pincode and not service:
		problems.append(_("We do not deliver to {0} yet.").format(pincode))
	if lines and subtotal < flt(s.minimum_order):
		problems.append(_("The minimum order is ₹{0}.").format(cint(s.minimum_order)))
	return {
		"lines": lines,
		"mrp_total": mrp,
		"subtotal": subtotal,
		"savings": flt(mrp - subtotal, 2),
		"delivery_fee": fee,
		"coupon": coupon if coupon_off else "",
		"coupon_discount": coupon_off,
		"coupon_error": coupon_error,
		"wallet_balance": rewards.balance(customer) if customer else 0,
		"wallet_used": wallet,
		"total": flt(subtotal - coupon_off - wallet + fee, 2),
		"rx_required": any(x["rx_required"] for x in lines),
		"delivery_by": str(add_days(nowdate(), service["days"])) if service else None,
		"cod_available": bool(service and service["cod"]),
		"online_available": bool(service and payments.gateway()),
		"problems": problems,
	}


@frappe.whitelist(allow_guest=True, methods=["POST"])
@rate_limit(limit=600, seconds=600)
def quote(items: list | str, pincode: str | None = None, coupon: str | None = None, use_wallet: bool = False):
	user = frappe.session.user
	customer = None if user == "Guest" else frappe.db.get_value("Customer", {"rx_user": user})
	return _build_quote(items, pincode, customer, coupon, use_wallet)


@frappe.whitelist(allow_guest=True, methods=["GET"])
def coupons():
	return frappe.get_all(
		"Rx Coupon",
		{"enabled": 1, "show_in_app": 1},
		["code", "description"],
		or_filters=[["valid_upto", "is", "not set"], ["valid_upto", ">=", nowdate()]],
		order_by="creation desc",
		limit=20,
	)


@frappe.whitelist(methods=["POST"])
def place(
	items: list | str,
	address: str,
	patient_name: str,
	expected_total: float,
	request_id: str,
	prescription: str | None = None,
	payment_method: str = "COD",
	coupon: str | None = None,
	use_wallet: bool = False,
):
	customer = current_customer()
	if not re.fullmatch(r"[\w-]{16,64}", request_id or ""):
		frappe.throw(_("Invalid request."))
	# One order at a time per customer. A retry after a lost reply returns the first order.
	frappe.db.get_value("Customer", customer, "name", for_update=True)
	done = frappe.db.get_value("Sales Order", {"rx_request_id": request_id, "customer": customer})
	if done:
		return get(done)

	patient_name = patient_name.strip()[:140]
	if not patient_name:
		frappe.throw(_("Enter the patient's name."))
	addr = own_address(address, customer)
	q = _build_quote(items, addr.pincode, customer, coupon, use_wallet, lock=True)
	if not q["lines"]:
		frappe.throw(_("Your cart is empty."))
	if q["problems"]:
		frappe.throw("<br>".join(q["problems"]))
	if q["coupon_error"]:
		frappe.throw(q["coupon_error"])
	online = payment_method == "Online"
	if not (q["online_available"] if online else payment_method == "COD" and q["cod_available"]):
		frappe.throw(_("This payment method is not available."))
	if abs(q["total"] - flt(expected_total)) > 0.01:
		frappe.throw(_("Prices have changed. Check your cart and try again."))
	if q["rx_required"]:
		_check_prescription(prescription, customer)
	else:
		prescription = None

	s = catalog.settings()
	so = frappe.get_doc(
		{
			"doctype": "Sales Order",
			"company": s.company,
			"customer": customer,
			"transaction_date": nowdate(),
			"delivery_date": q["delivery_by"],
			"selling_price_list": s.price_list,
			"ignore_pricing_rule": 1,
			"set_warehouse": s.warehouse,
			"shipping_address_name": addr.name,
			"customer_address": addr.name,
			"disable_rounded_total": 1,
			"items": [
				{
					"item_code": x["item_code"],
					"qty": x["qty"],
					"rate": x["price"],
					"price_list_rate": x["price"],
					"warehouse": s.warehouse,
					"delivery_date": q["delivery_by"],
				}
				for x in q["lines"]
			],
			"rx_app_order": 1,
			"rx_patient_name": patient_name,
			"rx_prescription": prescription,
			"rx_payment_method": payment_method,
			"rx_request_id": request_id,
			"rx_review_status": "Pending" if q["rx_required"] else "Not Required",
			"rx_payment_status": "Awaiting" if online else "",
			"rx_coupon": q["coupon"] or None,
			"rx_coupon_discount": q["coupon_discount"],
			"rx_wallet_used": q["wallet_used"],
			"apply_discount_on": "Grand Total",
			"discount_amount": flt(q["coupon_discount"] + q["wallet_used"], 2),
		}
	)
	if s.taxes_template:
		so.taxes_and_charges = s.taxes_template
		with system_user():
			so.set_taxes()
	if q["delivery_fee"]:
		if not s.delivery_account:
			frappe.throw(_("Set the Delivery Income Account in Rx Store Settings."))
		so.append(
			"taxes",
			{
				"charge_type": "Actual",
				"account_head": s.delivery_account,
				"description": _("Delivery"),
				"tax_amount": q["delivery_fee"],
			},
		)
	so.flags.rx_store = True
	with system_user():
		so.insert()
	if abs(flt(so.grand_total) - q["total"]) > 0.05:
		# Protects the customer from a tax template that adds to the price they were shown.
		frappe.throw(_("The order total does not match. Please contact support."))
	if q["wallet_used"]:
		rewards.add_entry(
			customer, -q["wallet_used"], "Used on Order", f"used:{so.name}", sales_order=so.name
		)
	if not q["rx_required"] and not online:
		with system_user():
			so.submit()
	so.db_set("owner", frappe.session.user, update_modified=False)
	return get(so.name)


def _check_prescription(name: str | None, customer: str):
	if not name:
		frappe.throw(_("Add a prescription for the medicines that need one."))
	rx = frappe.db.get_value("Rx Prescription", name, ["customer", "status", "valid_till"], as_dict=True)
	if not rx or rx.customer != customer:
		frappe.throw(_("Prescription not found."), frappe.DoesNotExistError)
	if rx.status == "Rejected" or (rx.valid_till and getdate(rx.valid_till) < getdate()):
		frappe.throw(_("This prescription can no longer be used. Upload a new one."))


CANCELLABLE = ("Payment pending", "In review", "Confirmed")


def _status(so) -> str:
	if so.docstatus == 2 or so.rx_review_status == "Cancelled":
		return "Cancelled"
	if so.rx_review_status == "Rejected":
		return "Rejected"
	if so.docstatus == 0 and so.rx_payment_status == "Awaiting":
		return "Payment pending"
	if so.docstatus == 0:
		return "In review"
	if so.rx_delivered_on:
		return "Delivered"
	if flt(so.per_delivered) >= 100:
		return "Shipped"
	return "Confirmed"


def _own_order(name: str):
	customer = current_customer()
	if frappe.db.get_value("Sales Order", {"name": name, "rx_app_order": 1}, "customer") != customer:
		frappe.throw(_("Order not found."), frappe.DoesNotExistError)
	return frappe.get_doc("Sales Order", name)


@frappe.whitelist(methods=["GET"])
def get(name: str):
	so = _own_order(name)
	status = _status(so)
	fee = sum(flt(t.tax_amount) for t in so.taxes if t.charge_type == "Actual")
	return {
		"name": so.name,
		"date": str(so.transaction_date),
		"status": status,
		"delivery_by": str(so.delivery_date),
		"patient_name": so.rx_patient_name,
		"payment_method": so.rx_payment_method,
		"prescription": so.rx_prescription,
		"reason": so.rx_rejection_reason or "",
		"address": re.sub(r"<br\s*/?>\n*", "\n", so.shipping_address or "").strip(),
		"delivery_fee": fee,
		"total": flt(so.grand_total),
		"can_cancel": status in CANCELLABLE and not flt(so.per_delivered),
		"can_pay": status == "Payment pending",
		"payment_status": so.rx_payment_status or "",
		"coupon": so.rx_coupon or "",
		"coupon_discount": flt(so.rx_coupon_discount),
		"wallet_used": flt(so.rx_wallet_used),
		"shipments": _shipments(name),
		"returnable": returns.returnable(so),
		"return_until": str(returns.last_day(so) or ""),
		"returns": [
			{**r, "refund_amount": flt(r.refund_amount)}
			for r in frappe.get_all(
				"Rx Return",
				{"sales_order": name},
				["name", "status", "refund_amount", "staff_note"],
				order_by="creation desc",
			)
		],
		"refunds": [
			{"amount": flt(r.amount), "done": r.status == "Done"}
			for r in frappe.get_all("Rx Refund", {"sales_order": name}, ["amount", "status"])
		],
		"refill_days": frappe.db.get_value("Rx Refill", {"sales_order": name}, "every_days") or 0,
		"lines": [
			{"item_code": d.item_code, "name": d.item_name, "qty": cint(d.qty), "price": flt(d.rate), "amount": flt(d.amount)}
			for d in so.items
		],
	}


@frappe.whitelist(methods=["GET"])
def history(start: int = 0):
	rows = frappe.get_all(
		"Sales Order",
		{"customer": current_customer(), "rx_app_order": 1},
		["name", "transaction_date", "grand_total", "docstatus", "per_delivered", "rx_review_status", "rx_delivered_on", "rx_payment_status"],
		order_by="creation desc",
		limit_start=max(int(start), 0),
		limit_page_length=20,
	)
	names = {r.name: [] for r in rows}
	if names:
		for d in frappe.get_all(
			"Sales Order Item", {"parent": ("in", list(names))}, ["parent", "item_name"], order_by="idx"
		):
			names[d.parent].append(d.item_name)
	return [
		{
			"name": r.name,
			"date": str(r.transaction_date),
			"total": flt(r.grand_total),
			"status": _status(r),
			"items": names[r.name],
		}
		for r in rows
	]


def _shipments(name: str) -> list[dict]:
	out = []
	for s in frappe.get_all(
		"Rx Shipment", {"sales_order": name}, ["name", "courier", "awb", "tracking_url", "status"], order_by="creation desc"
	):
		events = frappe.get_all(
			"Rx Shipment Event", {"parent": s.name}, ["time", "status", "location"], order_by="time desc", limit=20
		)
		url = s.tracking_url if (s.tracking_url or "").startswith("https://") else ""
		out.append(
			{
				"courier": s.courier,
				"awb": s.awb,
				"url": url,
				"status": s.status,
				"events": [{"time": str(e.time)[:16], "status": e.status, "location": e.location or ""} for e in events],
			}
		)
	return out


def _lock_own_order(name: str):
	_own_order(name)
	return frappe.get_doc("Sales Order", name, for_update=True)


@frappe.whitelist(methods=["POST"])
def cancel(name: str):
	so = _lock_own_order(name)
	if _status(so) not in CANCELLABLE or flt(so.per_delivered):
		frappe.throw(_("This order can no longer be cancelled."))
	orders.cancel(so)
	return get(name)


@frappe.whitelist(methods=["POST"])
@rate_limit(limit=60, seconds=3600)
def start_payment(name: str):
	return payments.start(_lock_own_order(name))


@frappe.whitelist(methods=["POST"])
@rate_limit(limit=60, seconds=3600)
def confirm_payment(name: str, payment_id: str, signature: str):
	payments.confirm(_lock_own_order(name), payment_id, signature)
	return get(name)


@frappe.whitelist(methods=["POST"])
def request_return(name: str, items: dict | str, reason: str, upi_id: str = ""):
	so = _lock_own_order(name)
	items = json.loads(items) if isinstance(items, str) else items
	if len(reason.strip()) < 3:
		frappe.throw(_("Tell us why you are returning this."))
	upi_id = upi_id.strip()
	if so.rx_payment_status != "Paid" and not re.fullmatch(r"[\w.\-]{2,100}@[A-Za-z][A-Za-z0-9]{1,30}", upi_id):
		frappe.throw(_("Enter the UPI ID that should get the refund, such as name@bank."))
	returns.request(so, {str(k): cint(v) for k, v in items.items()}, reason.strip()[:500], upi_id)
	return get(name)


@frappe.whitelist(methods=["POST"])
def set_refill(name: str, every_days: int):
	"""Reminds the customer to order again. 0 turns it off. Nothing is ordered automatically."""
	so = _own_order(name)
	days = cint(every_days)
	frappe.db.delete("Rx Refill", {"sales_order": name})
	if days:
		if days not in (15, 30, 60, 90):
			frappe.throw(_("Choose 15, 30, 60 or 90 days."))
		frappe.get_doc(
			{
				"doctype": "Rx Refill",
				"customer": so.customer,
				"sales_order": name,
				"every_days": days,
				"next_on": add_days(nowdate(), days),
			}
		).insert(ignore_permissions=True)
	return get(name)
