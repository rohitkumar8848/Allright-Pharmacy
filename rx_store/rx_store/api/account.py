import re

import frappe
from frappe import _
from frappe.rate_limiter import rate_limit
from frappe.utils import now_datetime, validate_email_address

from rx_store import auth, catalog, rewards


@frappe.whitelist(allow_guest=True, methods=["POST"])
@rate_limit(limit=20, seconds=3600)
def request_otp(mobile: str):
	return auth.send_otp(mobile)


@frappe.whitelist(allow_guest=True, methods=["POST"])
@rate_limit(limit=60, seconds=3600)
def verify_otp(mobile: str, code: str, device: str | None = None):
	mobile = auth.normalise_mobile(mobile)
	auth.check_otp(mobile, code)
	user, is_new = auth.get_or_create_customer(mobile)
	return {"token": auth.create_session(user, device), "is_new": is_new}


@frappe.whitelist(methods=["POST"])
def logout():
	auth.current_customer()
	frappe.db.delete("Rx Device Session", {"token_hash": auth.current_token_hash()})


@frappe.whitelist(methods=["GET"])
def me():
	c = frappe.get_doc("Customer", auth.current_customer())
	named = not c.customer_name.startswith("App Customer ")
	email = frappe.db.get_value("Contact", _contact(c.name), "email_id")
	return {"name": c.customer_name if named else "", "mobile": c.rx_mobile, "email": email or ""}


def _contact(customer: str) -> str:
	return frappe.db.get_value(
		"Dynamic Link", {"link_doctype": "Customer", "link_name": customer, "parenttype": "Contact"}, "parent"
	)


@frappe.whitelist(methods=["POST"])
def update_profile(name: str, email: str | None = None):
	customer = auth.current_customer()
	name = name.strip()[:100]
	if len(name) < 2:
		frappe.throw(_("Enter your name."))
	if email:
		validate_email_address(email, throw=True)
	doc = frappe.get_doc("Customer", customer)
	doc.customer_name = name
	doc.save(ignore_permissions=True)
	contact = frappe.get_doc("Contact", _contact(customer))
	contact.first_name = name
	contact.set("email_ids", [{"email_id": email, "is_primary": 1}] if email else [])
	contact.save(ignore_permissions=True)
	frappe.db.set_value("User", frappe.session.user, "first_name", name)
	return me()


@frappe.whitelist(methods=["POST"])
def delete_account():
	"""Closes the login. Order and prescription records stay, because pharmacies must keep them by law."""
	customer = auth.current_customer()
	open_orders = frappe.get_all(
		"Sales Order",
		{"customer": customer, "rx_app_order": 1, "docstatus": 1, "rx_delivered_on": ("is", "not set"), "status": ("!=", "Closed")},
		limit=1,
	) or frappe.get_all(
		"Sales Order", {"customer": customer, "docstatus": 0, "rx_review_status": "Pending"}, limit=1
	)
	if frappe.db.exists("Rx Consultation", {"customer": customer, "status": "Booked"}):
		frappe.throw(_("You have a consultation booked. Cancel it first."))
	if open_orders:
		frappe.throw(_("You have an order in progress. Cancel it or wait for delivery first."))
	user = frappe.session.user
	frappe.db.delete("Rx Device Session", {"user": user})
	frappe.db.delete("Rx Refill", {"customer": customer})
	frappe.db.delete("Rx Notification", {"customer": customer})
	frappe.db.set_value("User", user, "enabled", 0)
	frappe.db.set_value(
		"Customer", customer, {"rx_mobile": None, "rx_user": None, "rx_referral_code": None, "rx_deletion_requested_on": now_datetime()}
	)


ADDRESS_FIELDS = ["name", "address_title", "address_line1", "address_line2", "city", "state", "pincode", "phone"]


def own_address(name: str, customer: str):
	linked = frappe.db.exists(
		"Dynamic Link",
		{"parenttype": "Address", "parent": name, "link_doctype": "Customer", "link_name": customer},
	)
	if not linked or frappe.db.get_value("Address", name, "disabled"):
		frappe.throw(_("Address not found."), frappe.DoesNotExistError)
	return frappe.get_doc("Address", name)


@frappe.whitelist(methods=["GET"])
def addresses():
	names = frappe.get_all(
		"Dynamic Link",
		{"parenttype": "Address", "link_doctype": "Customer", "link_name": auth.current_customer()},
		pluck="parent",
	)
	if not names:
		return []
	return frappe.get_all(
		"Address", {"name": ("in", names), "disabled": 0}, ADDRESS_FIELDS, order_by="modified desc"
	)


@frappe.whitelist(methods=["POST"])
def save_address(
	address_title: str,
	address_line1: str,
	city: str,
	state: str,
	pincode: str,
	phone: str,
	address_line2: str | None = None,
	name: str | None = None,
):
	customer = auth.current_customer()
	if not re.fullmatch(r"[1-9]\d{5}", pincode.strip()):
		frappe.throw(_("Enter a valid 6-digit PIN code."))
	for value in (address_title, address_line1, city, state):
		if not value.strip():
			frappe.throw(_("Fill in every address field."))
	if name:
		# Past orders point at the old address, so retire it and save a new one.
		own_address(name, customer).db_set("disabled", 1)
	doc = frappe.get_doc(
		{
			"doctype": "Address",
			"address_title": address_title.strip()[:100],
			"address_type": "Shipping",
			"address_line1": address_line1.strip()[:200],
			"address_line2": (address_line2 or "").strip()[:200],
			"city": city.strip(),
			"state": state.strip(),
			"country": "India",
			"pincode": pincode.strip(),
			"phone": auth.normalise_mobile(phone),
			"links": [{"link_doctype": "Customer", "link_name": customer}],
		}
	).insert(ignore_permissions=True)
	return {k: doc.get(k) for k in ADDRESS_FIELDS}


@frappe.whitelist(methods=["POST"])
def delete_address(name: str):
	own_address(name, auth.current_customer()).db_set("disabled", 1)


@frappe.whitelist(methods=["GET"])
def wallet():
	customer = auth.current_customer()
	s = catalog.settings()
	entries = frappe.get_all(
		"Rx Wallet Entry",
		{"customer": customer},
		["amount", "kind", "sales_order", "note", "creation"],
		order_by="creation desc",
		limit=50,
	)
	return {
		"balance": rewards.balance(customer),
		"most_percent": s.wallet_max_percent,
		"entries": [
			{"amount": e.amount, "text": e.note or _(e.kind), "order": e.sales_order or "", "date": str(e.creation)[:10]}
			for e in entries
		],
		"code": rewards.referral_code(customer) if s.referral_reward or s.referral_welcome else "",
		"friend_gets": s.referral_welcome,
		"you_get": s.referral_reward,
		"can_use_code": bool(
			(s.referral_reward or s.referral_welcome)
			and not frappe.db.get_value("Customer", customer, "rx_referred_by")
			and not rewards.count_orders(customer)
		),
		"app_link": s.app_link or "",
	}


@frappe.whitelist(methods=["POST"])
@rate_limit(limit=20, seconds=3600)
def use_referral(code: str):
	rewards.apply_referral(auth.current_customer(), code)
	return wallet()


@frappe.whitelist(methods=["GET"])
def notifications():
	rows = frappe.get_all(
		"Rx Notification",
		{"customer": auth.current_customer()},
		["name", "title", "body", "screen", "reference", "is_read", "creation"],
		order_by="creation desc",
		limit=50,
	)
	return [
		{**r, "body": r.body or "", "screen": r.screen or "", "reference": r.reference or "", "creation": str(r.creation)[:16]}
		for r in rows
	]


@frappe.whitelist(methods=["POST"])
def read_notifications():
	frappe.db.set_value("Rx Notification", {"customer": auth.current_customer(), "is_read": 0}, "is_read", 1)


@frappe.whitelist(methods=["POST"])
def save_push_token(push_token: str):
	"""Ties this phone's push address to its session, so signing out stops the messages."""
	auth.current_customer()
	push_token = push_token[:1000]
	frappe.db.set_value("Rx Device Session", {"push_token": push_token}, "push_token", None)
	frappe.db.set_value("Rx Device Session", {"token_hash": auth.current_token_hash()}, "push_token", push_token)
