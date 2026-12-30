"""Online payment through Razorpay, with a pretend gateway for test sites.

An order is paid only when Razorpay's signature or its own API says so. The app's word is never enough.
"""

import hashlib
import hmac

import frappe
import requests
from frappe import _
from frappe.utils import cint, flt, now_datetime, nowdate

from rx_store.auth import system_user, test_mode

API = "https://api.razorpay.com/v1"


def settings():
	return frappe.get_cached_doc("Rx Store Settings")


def gateway() -> str | None:
	s = settings()
	if not s.payment_account:
		return None
	if s.payment_gateway == "Razorpay" and s.razorpay_key_id:
		return "Razorpay"
	return "Test" if s.payment_gateway == "Test" and test_mode() else None


def _razorpay(method: str, path: str, body: dict | None = None) -> dict:
	s = settings()
	r = requests.request(
		method, f"{API}/{path}", json=body, auth=(s.razorpay_key_id, s.get_password("razorpay_key_secret")), timeout=20
	)
	if not r.ok:
		frappe.log_error("Razorpay request failed", f"{method} {path}\n{r.status_code} {r.text[:2000]}")
		frappe.throw(_("The payment service did not accept the request. Try again."))
	return r.json()


def _sign(message: bytes, secret: str) -> str:
	return hmac.new(secret.encode(), message, hashlib.sha256).hexdigest()


def paise(amount) -> int:
	return round(flt(amount) * 100)


def start(so) -> dict:
	"""Details that the app needs to open the payment screen."""
	if so.docstatus != 0 or so.rx_payment_status != "Awaiting" or so.rx_review_status in ("Cancelled", "Rejected"):
		frappe.throw(_("This order is not waiting for a payment."))
	kind = gateway()
	if not kind:
		frappe.throw(_("Online payment is not available right now."))
	if not so.rx_gateway_order:
		if kind == "Test":
			order_id = f"test_{frappe.generate_hash(length=14)}"
		else:
			order_id = _razorpay(
				"POST", "orders", {"amount": paise(so.grand_total), "currency": "INR", "receipt": so.name}
			)["id"]
		so.db_set("rx_gateway_order", order_id)
	return {
		"gateway": kind,
		"key": settings().razorpay_key_id if kind == "Razorpay" else "",
		"gateway_order": so.rx_gateway_order,
		"amount": paise(so.grand_total),
		"store_name": settings().store_name,
		"order": so.name,
	}


def confirm(so, payment_id: str, signature: str):
	if so.rx_payment_status == "Paid":
		return
	if gateway() == "Test" and (so.rx_gateway_order or "").startswith("test_"):
		if signature != "test":
			frappe.throw(_("The payment could not be verified."))
		return mark_paid(so.name, payment_id)
	secret = settings().get_password("razorpay_key_secret")
	expected = _sign(f"{so.rx_gateway_order}|{payment_id}".encode(), secret)
	if not so.rx_gateway_order or not hmac.compare_digest(expected, signature or ""):
		frappe.throw(_("The payment could not be verified."))
	payment = _razorpay("GET", f"payments/{payment_id}")
	if payment.get("status") == "authorized":
		payment = _razorpay(
			"POST", f"payments/{payment_id}/capture", {"amount": payment["amount"], "currency": payment["currency"]}
		)
	accept(payment)


def accept(payment: dict):
	"""`payment` came from Razorpay's API or a signed webhook."""
	name = frappe.db.get_value("Sales Order", {"rx_gateway_order": payment.get("order_id") or "-"})
	if not name or payment.get("status") != "captured":
		return
	if payment.get("currency") != "INR" or cint(payment.get("amount")) != paise(
		frappe.db.get_value("Sales Order", name, "grand_total")
	):
		frappe.log_error("Payment amount does not match the order", f"{name}\n{payment.get('id')}")
		return
	mark_paid(name, payment["id"])


def verify_webhook(body: bytes, signature: str) -> bool:
	secret = settings().get_password("razorpay_webhook_secret", raise_exception=False)
	return bool(secret and signature and hmac.compare_digest(_sign(body, secret), signature))


def mark_paid(name: str, payment_id: str):
	so = frappe.get_doc("Sales Order", name, for_update=True)
	if so.rx_payment_id == payment_id:
		return  # the app and the webhook both report the same payment
	if so.rx_payment_id:
		return refund_payment(so, payment_id, so.grand_total, _("Paid twice"))
	so.db_set({"rx_payment_status": "Paid", "rx_payment_id": payment_id})
	if so.docstatus == 2 or so.rx_review_status in ("Cancelled", "Rejected"):
		return refund_payment(so, payment_id, so.grand_total, _("Paid after the order was cancelled"))
	if so.docstatus == 0 and so.rx_review_status == "Not Required":
		so.reload()
		so.flags.rx_store = True
		with system_user():
			so.submit()


def record_payment(so):
	"""Books the money in ERPNext as an advance against the submitted order."""
	from erpnext.accounts.doctype.payment_entry.payment_entry import get_payment_entry

	with system_user():
		pe = get_payment_entry("Sales Order", so.name, bank_account=settings().payment_account)
		pe.reference_no = so.rx_payment_id
		pe.reference_date = nowdate()
		pe.insert()
		pe.submit()


def cancel_payment_entries(so):
	names = frappe.get_all(
		"Payment Entry Reference",
		{"reference_doctype": "Sales Order", "reference_name": so.name, "docstatus": 1},
		pluck="parent",
		distinct=True,
	)
	for name in names:
		pe = frappe.get_doc("Payment Entry", name)
		if pe.reference_no == so.rx_payment_id:
			pe.cancel()


def refund_payment(so, payment_id: str | None, amount: float, reason: str, key: str | None = None, upi_id: str = ""):
	"""Queues a refund. Online payments go back through the gateway, cash is refunded by staff."""
	key = key or f"cancel:{payment_id}"
	if flt(amount) <= 0 or frappe.db.exists("Rx Refund", {"unique_key": key}):
		return
	doc = frappe.get_doc(
		{
			"doctype": "Rx Refund",
			"sales_order": so.name,
			"amount": flt(amount, 2),
			"method": "Gateway" if payment_id else "Manual",
			"payment_id": payment_id,
			"reason": reason,
			"upi_id": upi_id,
			"unique_key": key,
		}
	).insert(ignore_permissions=True)
	if payment_id:
		frappe.enqueue("rx_store.payments.send_refund", queue="short", enqueue_after_commit=True, refund=doc.name)


def send_refund(refund: str):
	r = frappe.get_doc("Rx Refund", refund, for_update=True)
	if r.method != "Gateway" or r.status == "Done":
		return
	if r.payment_id.startswith("test_"):
		refund_id = f"test_{r.name}"
	else:
		# A lost reply must not send the money twice, so look for this refund before asking for it.
		sent = _razorpay("GET", f"payments/{r.payment_id}/refunds").get("items", [])
		found = next((x for x in sent if (x.get("notes") or {}).get("refund") == r.name), None)
		refund_id = (
			found
			or _razorpay(
				"POST", f"payments/{r.payment_id}/refund", {"amount": paise(r.amount), "notes": {"refund": r.name}}
			)
		)["id"]
	r.update({"status": "Done", "gateway_refund_id": refund_id, "error": None})
	r.save(ignore_permissions=True)


def on_refund_done(r):
	from rx_store.notify import notify

	so = frappe.db.get_value(
		"Sales Order", r.sales_order, ["customer", "grand_total", "rx_payment_status"], as_dict=True
	)
	if so.rx_payment_status == "Paid" and flt(r.amount) >= flt(so.grand_total):
		frappe.db.set_value("Sales Order", r.sales_order, "rx_payment_status", "Refunded")
	notify(
		so.customer,
		_("Refund of ₹{0} sent").format(f"{flt(r.amount):g}"),
		_("Banks usually take a few days to show it."),
		"order",
		r.sales_order,
	)


def process_refunds():
	"""Retries refunds whose background job was lost or failed."""
	for name in frappe.get_all("Rx Refund", {"method": "Gateway", "status": ("!=", "Done")}, pluck="name", limit=50):
		try:
			send_refund(name)
			frappe.db.commit()
		except Exception:
			frappe.db.rollback()
			frappe.db.set_value("Rx Refund", name, {"status": "Failed", "error": f"{now_datetime()}: see Error Log"})
			frappe.db.commit()
