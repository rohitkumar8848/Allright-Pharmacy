"""What happens around an app order after it is placed."""

import frappe
from frappe import _
from frappe.utils import add_to_date, flt, get_datetime, now_datetime

from rx_store import payments, rewards
from rx_store.auth import system_user
from rx_store.notify import notify

UNPAID_MINUTES = 30


def on_submit(doc, method=None):
	if not doc.rx_app_order:
		return
	if doc.rx_payment_status == "Paid":
		payments.record_payment(doc)
	notify(doc.customer, _("Order confirmed"), _("We are packing your order."), "order", doc.name)


def release(so, reason: str):
	"""Undoes the money side of an order that will not go ahead. Safe to call twice."""
	rewards.return_credit(so)
	if so.rx_payment_status == "Paid":
		payments.refund_payment(so, so.rx_payment_id, so.grand_total, reason)


def on_cancel(doc, method=None):
	if doc.rx_app_order:
		release(doc, _("Order cancelled"))
		notify(doc.customer, _("Order cancelled"), "", "order", doc.name)


def on_trash(doc, method=None):
	if doc.rx_app_order and doc.docstatus == 0 and doc.rx_review_status not in ("Rejected", "Cancelled"):
		frappe.throw(_("Reject or cancel this app order instead, so that the customer is told and refunded."))


def cancel(so, reason: str = ""):
	"""Cancels for the customer, or when a payment never came."""
	so.flags.rx_store = True
	with system_user():
		if so.docstatus == 0:
			so.rx_review_status = "Cancelled"
			so.save()
			release(so, reason or _("Order cancelled"))
		else:
			payments.cancel_payment_entries(so)
			so.reload()
			so.flags.rx_store = True
			so.cancel()


def expire_unpaid():
	for name in frappe.get_all(
		"Sales Order",
		{
			"rx_payment_status": "Awaiting",
			"docstatus": 0,
			"rx_review_status": ("!=", "Cancelled"),
			"creation": ("<", add_to_date(now_datetime(), minutes=-UNPAID_MINUTES)),
		},
		pluck="name",
	):
		so = frappe.get_doc("Sales Order", name, for_update=True)
		if so.rx_payment_status == "Awaiting" and so.docstatus == 0:
			cancel(so)
		frappe.db.commit()


def on_delivery_note(doc, method=None):
	if doc.is_return:
		return
	for name in {d.against_sales_order for d in doc.items if d.against_sales_order}:
		so = frappe.db.get_value("Sales Order", name, ["customer", "rx_app_order", "per_delivered"], as_dict=True)
		if so.rx_app_order:
			notify(so.customer, _("Your order is on its way"), "", "order", name)


def deliver(name: str, when=None):
	so = frappe.get_doc("Sales Order", name, for_update=True)
	if so.rx_delivered_on or so.docstatus != 1 or flt(so.per_delivered) < 100:
		return
	so.db_set("rx_delivered_on", when or now_datetime())
	notify(so.customer, _("Order delivered"), _("Thank you for ordering with us."), "order", name)
	rewards.reward_referrer(so)


# Courier tracking

# Shiprocket and most couriers use these words. The first match wins.
COURIER_STATUS = (
	("RTO", "Returning"),
	("CANCEL", "Cancelled"),
	("UNDELIVERED", "Delivery failed"),
	("OUT FOR DELIVERY", "Out for delivery"),
	("DELIVERED", "Delivered"),
	("PICKED UP", "Picked up"),
	("TRANSIT", "In transit"),
	("SHIPPED", "In transit"),
)


def update_shipment(awb: str, status_text: str, when=None, location: str = ""):
	name = frappe.db.get_value("Rx Shipment", {"awb": awb})
	if not name:
		return
	doc = frappe.get_doc("Rx Shipment", name, for_update=True)
	text = (status_text or "").strip()[:140]
	when = get_datetime(when) if when else now_datetime()
	if not text or any(e.status == text and get_datetime(e.time) == when for e in doc.events):
		return  # couriers repeat their messages
	doc.append("events", {"time": when, "status": text, "location": (location or "")[:140]})
	status = next((ours for word, ours in COURIER_STATUS if word in text.upper()), None)
	if status and doc.status != "Delivered":
		doc.status = status
	doc.save(ignore_permissions=True)


@frappe.whitelist(methods=["POST"])
def add_tracking(sales_order: str, courier: str, awb: str, tracking_url: str | None = None):
	so = frappe.get_doc("Sales Order", sales_order)
	so.check_permission("write")
	if not so.rx_app_order or so.docstatus != 1:
		frappe.throw(_("Confirm the order first."))
	return (
		frappe.get_doc(
			{
				"doctype": "Rx Shipment",
				"sales_order": so.name,
				"courier": courier,
				"awb": awb.strip(),
				"tracking_url": tracking_url,
			}
		)
		.insert()
		.name
	)
