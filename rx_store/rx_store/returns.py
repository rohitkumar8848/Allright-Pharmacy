"""Returns within the return window. Staff decide, then ERPNext books the stock and the refund."""

import frappe
from frappe import _
from frappe.utils import add_days, flt, getdate

from rx_store import payments
from rx_store.auth import system_user
from rx_store.notify import notify


def last_day(so):
	days = frappe.get_cached_doc("Rx Store Settings").return_days
	return add_days(getdate(so.rx_delivered_on), days) if so.rx_delivered_on and days else None


def returnable(so) -> dict[str, float]:
	"""Packs of each item that can still be returned."""
	until = last_day(so)
	if so.docstatus != 1 or not until or until < getdate():
		return {}
	left = {}
	for d in so.items:
		left[d.item_code] = left.get(d.item_code, 0) + flt(d.qty)
	for code, qty in frappe.db.sql(
		"""SELECT i.item_code, SUM(i.qty) FROM `tabRx Return Item` i JOIN `tabRx Return` r ON r.name = i.parent
		WHERE r.sales_order = %s AND r.status != 'Rejected' GROUP BY i.item_code""",
		so.name,
	):
		left[code] = left.get(code, 0) - flt(qty)
	return {k: v for k, v in left.items() if v > 0}


def refund_for(so, items) -> float:
	"""The customer's share of what they paid for these packs. Delivery is not refunded."""
	fee = sum(flt(t.tax_amount) for t in so.taxes if t.charge_type == "Actual")
	full = sum(flt(d.amount) for d in so.items)
	rate = {d.item_code: flt(d.rate) for d in so.items}
	value = sum(rate.get(i.item_code, 0) * flt(i.qty) for i in items)
	return flt(value / full * (flt(so.grand_total) - fee), 2) if full else 0


def request(so, items: dict[str, int], reason: str, upi_id: str):
	left = returnable(so)
	rows = [(c, q) for c, q in items.items() if q > 0]
	if not rows:
		frappe.throw(_("Choose what you want to return."))
	for code, qty in rows:
		if qty > left.get(code, 0):
			frappe.throw(_("Some of these items can no longer be returned."))
	names = {d.item_code: d.item_name for d in so.items}
	doc = frappe.get_doc(
		{
			"doctype": "Rx Return",
			"sales_order": so.name,
			"customer": so.customer,
			"reason": reason,
			"upi_id": upi_id,
			"items": [{"item_code": c, "item_name": names[c], "qty": q} for c, q in rows],
		}
	)
	doc.refund_amount = refund_for(so, doc.items)
	return doc.insert(ignore_permissions=True)


def _staff(name: str, status: str):
	doc = frappe.get_doc("Rx Return", name, for_update=True)
	doc.check_permission("write")
	if doc.status != status:
		frappe.throw(_("This return is already {0}.").format(doc.status))
	return doc


@frappe.whitelist(methods=["POST"])
def decide(name: str, approve: int, note: str | None = None):
	doc = _staff(name, "Requested")
	doc.status = "Approved" if int(approve) else "Rejected"
	doc.staff_note = note
	if doc.status == "Rejected" and not (note or "").strip():
		frappe.throw(_("Give the customer a reason."))
	doc.save()
	title = _("Return approved") if doc.status == "Approved" else _("Return not approved")
	notify(doc.customer, title, _("Open the order for details."), "order", doc.sales_order)


@frappe.whitelist(methods=["POST"])
def receive(name: str):
	"""The parcel is back: returns the stock in ERPNext and starts the refund."""
	from erpnext.controllers.sales_and_purchase_return import make_return_doc

	doc = _staff(name, "Approved")
	so = frappe.get_doc("Sales Order", doc.sales_order)
	warehouse = frappe.get_cached_doc("Rx Store Settings").returns_warehouse
	if not warehouse:
		frappe.throw(_("Set the Returns Warehouse in Rx Store Settings."))
	want = {}
	for i in doc.items:
		want[i.item_code] = want.get(i.item_code, 0) + flt(i.qty)
	notes = frappe.get_all(
		"Delivery Note Item",
		{"against_sales_order": so.name, "docstatus": 1, "qty": (">", 0)},
		pluck="parent",
		distinct=True,
	)
	with system_user():
		for dn in notes:
			back = make_return_doc("Delivery Note", dn)
			keep = []
			for row in back.items:
				take = min(want.get(row.item_code, 0), abs(flt(row.qty)))
				if take > 0:
					want[row.item_code] -= take
					row.qty = -take
					row.warehouse = warehouse
					keep.append(row)
			if keep:
				back.set("items", keep)
				back.set_warehouse = warehouse
				# The order's discount and delivery fee are settled by the refund, not by this stock document.
				back.set("taxes", [])
				back.discount_amount = 0
				back.insert()
				back.submit()
	if any(q > 0 for q in want.values()):
		frappe.throw(_("ERPNext has fewer delivered packs than this return asks for."))
	doc.status = "Received"
	doc.save()
	payments.refund_payment(
		so,
		so.rx_payment_id if so.rx_payment_status == "Paid" else None,
		doc.refund_amount,
		_("Return {0}").format(doc.name),
		key=f"return:{doc.name}",
		upi_id=doc.upi_id,
	)
