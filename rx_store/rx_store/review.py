"""Pharmacist review. An app order with a prescription medicine stays a draft until a pharmacist approves it."""

import frappe
from frappe import _
from frappe.utils import add_months, getdate, now_datetime

from rx_store import orders
from rx_store.auth import system_user
from rx_store.catalog import PRESCRIPTION_SCHEDULES, sellable_qty
from rx_store.notify import notify

ROLE = "Rx Pharmacist"
PROTECTED = (
	"rx_app_order",
	"rx_review_status",
	"rx_reviewed_by",
	"rx_reviewed_on",
	"rx_prescription",
	"rx_payment_method",
	"rx_payment_status",
	"rx_gateway_order",
	"rx_payment_id",
	"rx_coupon",
	"rx_coupon_discount",
	"rx_wallet_used",
)


def needs_prescription(items) -> bool:
	codes = [d.item_code for d in items]
	return bool(
		codes
		and frappe.db.exists("Item", {"name": ("in", codes), "rx_schedule": ("in", PRESCRIPTION_SCHEDULES)})
	)


def validate_review_fields(doc, method=None):
	"""Read-only fields can still be written through the API, so refuse changes from outside this app."""
	if doc.flags.rx_store:
		return
	before = doc.get_doc_before_save()
	for field in PROTECTED:
		if (doc.get(field) or None) != ((before.get(field) if before else None) or None):
			frappe.throw(_("{0} can only be changed by the prescription review.").format(doc.meta.get_label(field)))


def require_approved_prescription(doc, method=None):
	if not doc.rx_app_order:
		return
	if doc.rx_review_status in ("Rejected", "Cancelled"):
		frappe.throw(_("This app order was {0}.").format(doc.rx_review_status.lower()))
	if doc.rx_payment_method == "Online" and doc.rx_payment_status != "Paid":
		frappe.throw(_("The customer has not paid for this order yet."))
	if needs_prescription(doc.items) and doc.rx_review_status != "Approved":
		frappe.throw(_("A pharmacist must approve the prescription before this order is submitted."))


def _pending_order(name: str):
	frappe.only_for(ROLE)
	so = frappe.get_doc("Sales Order", name, for_update=True)
	if not so.rx_app_order or so.docstatus != 0 or so.rx_review_status != "Pending":
		frappe.throw(_("This order is not waiting for a prescription review."))
	if so.rx_payment_status == "Awaiting":
		frappe.throw(_("The customer has not paid for this order yet."))
	return so


@frappe.whitelist(methods=["POST"])
def approve(
	sales_order: str,
	doctor_name: str,
	prescription_date: str,
	doctor_registration_no: str | None = None,
	valid_till: str | None = None,
):
	so = _pending_order(sales_order)
	issued = getdate(prescription_date)
	expiry = getdate(valid_till or add_months(issued, 6))
	if issued > getdate():
		frappe.throw(_("The prescription date is in the future."))
	if expiry < getdate():
		frappe.throw(_("This prescription has expired."))
	for d in so.items:
		if sellable_qty(d.item_code, so.set_warehouse) < d.stock_qty:
			frappe.throw(_("Not enough unexpired stock of {0}.").format(d.item_name))

	rx = frappe.get_doc("Rx Prescription", so.rx_prescription)
	rx.update(
		{
			"status": "Approved",
			"doctor_name": doctor_name,
			"doctor_registration_no": doctor_registration_no,
			"prescription_date": issued,
			"valid_till": expiry,
			"reviewed_by": frappe.session.user,
			"rejection_reason": None,
		}
	)
	rx.save(ignore_permissions=True)
	so.update(
		{"rx_review_status": "Approved", "rx_reviewed_by": frappe.session.user, "rx_reviewed_on": now_datetime()}
	)
	so.flags.rx_store = True
	with system_user():
		so.submit()


@frappe.whitelist(methods=["POST"])
def reject(sales_order: str, reason: str):
	so = _pending_order(sales_order)
	if not reason.strip():
		frappe.throw(_("Give the customer a reason."))
	so.update(
		{
			"rx_review_status": "Rejected",
			"rx_reviewed_by": frappe.session.user,
			"rx_reviewed_on": now_datetime(),
			"rx_rejection_reason": reason,
		}
	)
	so.flags.rx_store = True
	with system_user():
		so.save()
	rx = frappe.get_doc("Rx Prescription", so.rx_prescription)
	# A prescription approved for an earlier order stays valid for the medicines it does cover.
	if rx.status != "Approved":
		rx.update({"status": "Rejected", "rejection_reason": reason, "reviewed_by": frappe.session.user})
		rx.save(ignore_permissions=True)
	orders.release(so, _("Prescription not approved"))
	notify(
		so.customer,
		_("We could not approve your prescription"),
		_("Open the order to see why. Any payment will be refunded."),
		"order",
		so.name,
	)


@frappe.whitelist(methods=["POST"])
def mark_delivered(sales_order: str):
	so = frappe.get_doc("Sales Order", sales_order)
	so.check_permission("write")
	if not so.rx_app_order or so.docstatus != 1 or so.per_delivered < 100:
		frappe.throw(_("Submit the Delivery Note first."))
	orders.deliver(so.name)
