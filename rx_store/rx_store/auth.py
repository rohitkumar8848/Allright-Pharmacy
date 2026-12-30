"""Sign-in for app customers.

A customer proves that they hold a mobile number with a one-time code and gets a random token for
that device. Only a hash of the token is stored. The token travels as `Authorization: RxBearer <token>`
and only ever signs in a website user that belongs to a customer, never a member of staff.
"""

import hashlib
import hmac
import re
import secrets
from contextlib import contextmanager

import frappe
from frappe import _
from frappe.utils import add_days, now_datetime

SCHEME = "rxbearer"
SESSION_DAYS = 180
OTP_SECONDS = 300
OTP_ATTEMPTS = 5
OTP_PER_HOUR = 5


def _hash(value: str) -> str:
	return hashlib.sha256(value.encode()).hexdigest()


def authenticate():
	parts = (frappe.get_request_header("Authorization") or "").split(" ")
	if len(parts) != 2 or parts[0].lower() != SCHEME:
		return
	session = frappe.db.get_value(
		"Rx Device Session", {"token_hash": _hash(parts[1])}, ["user", "expires_on"], as_dict=True
	)
	if not session or session.expires_on < now_datetime():
		return
	user = frappe.db.get_value("User", session.user, ["enabled", "user_type"], as_dict=True)
	if not user or not user.enabled or user.user_type != "Website User":
		return
	form_dict = frappe.local.form_dict
	frappe.set_user(session.user)
	frappe.local.form_dict = form_dict


def current_token_hash() -> str | None:
	parts = (frappe.get_request_header("Authorization") or "").split(" ")
	return _hash(parts[1]) if len(parts) == 2 and parts[0].lower() == SCHEME else None


def normalise_mobile(mobile: str) -> str:
	digits = re.sub(r"\D", "", mobile or "")
	if len(digits) == 12 and digits.startswith("91"):
		digits = digits[2:]
	if len(digits) == 11 and digits.startswith("0"):
		digits = digits[1:]
	if not re.fullmatch(r"[6-9]\d{9}", digits):
		frappe.throw(_("Enter a valid 10-digit mobile number."))
	return digits


def _bump(key: str, seconds: int) -> int:
	"""Atomic counter, so parallel requests cannot slip past a limit."""
	cache = frappe.cache()
	key = cache.make_key(key)
	count = cache.incr(key)
	if count == 1:
		cache.expire(key, seconds)
	return count


def send_otp(mobile: str) -> dict:
	mobile = normalise_mobile(mobile)
	if _bump(f"rx_otp_sent:{mobile}", 3600) > OTP_PER_HOUR:
		frappe.throw(_("Too many codes requested. Try again in an hour."), frappe.RateLimitExceededError)

	code = f"{secrets.randbelow(10**6):06d}"
	frappe.cache().set_value(f"rx_otp:{mobile}", _hash(mobile + code), expires_in_sec=OTP_SECONDS)
	frappe.cache().delete_value(f"rx_otp_tries:{mobile}")

	if test_mode():
		return {"sent": True, "test_code": code}

	from frappe.core.doctype.sms_settings import sms_settings

	store = frappe.db.get_single_value("Rx Store Settings", "store_name")
	message = _("{0} is your {1} login code. It is valid for 5 minutes. Do not share it.").format(code, store)
	# The public send_sms checks for a staff role, which a customer signing in cannot have.
	send = getattr(sms_settings, "_send_sms", None) or sms_settings.send_sms
	send([mobile], message, success_msg=False)
	return {"sent": True}


def test_mode() -> bool:
	"""Set only in site_config.json. Returns codes to the app, so never use it on a live site."""
	return bool(frappe.conf.get("rx_store_test_mode"))


def check_otp(mobile: str, code: str):
	if _bump(f"rx_otp_tries:{mobile}", OTP_SECONDS) > OTP_ATTEMPTS:
		frappe.throw(_("Too many wrong codes. Request a new one."), frappe.RateLimitExceededError)
	expected = frappe.cache().get_value(f"rx_otp:{mobile}", expires=True)
	if not expected or not hmac.compare_digest(expected, _hash(mobile + str(code).strip())):
		frappe.throw(_("That code is wrong or has expired."))
	frappe.cache().delete_value(f"rx_otp:{mobile}")


def get_or_create_customer(mobile: str) -> tuple[str, bool]:
	existing = frappe.db.get_value("Customer", {"rx_mobile": mobile}, ["name", "rx_user"], as_dict=True)
	if existing:
		return existing.rx_user, False

	settings = frappe.get_cached_doc("Rx Store Settings")
	user = frappe.get_doc(
		{
			"doctype": "User",
			"email": f"{mobile}.{secrets.token_hex(3)}@app-customer.example.com",
			"first_name": _("App Customer"),
			"user_type": "Website User",
			"send_welcome_email": 0,
		}
	)
	user.flags.no_welcome_mail = True
	user.flags.ignore_permissions = True
	user.insert()
	customer = frappe.get_doc(
		{
			"doctype": "Customer",
			"customer_name": f"App Customer {mobile[-4:]}",
			"customer_type": "Individual",
			"customer_group": settings.customer_group,
			"territory": settings.territory,
			"rx_mobile": mobile,
			"rx_user": user.name,
		}
	).insert(ignore_permissions=True)
	frappe.get_doc(
		{
			"doctype": "Contact",
			"first_name": customer.customer_name,
			"phone_nos": [{"phone": mobile, "is_primary_mobile_no": 1}],
			"links": [{"link_doctype": "Customer", "link_name": customer.name}],
		}
	).insert(ignore_permissions=True)
	return user.name, True


def create_session(user: str, device: str | None) -> str:
	token = secrets.token_urlsafe(32)
	frappe.get_doc(
		{
			"doctype": "Rx Device Session",
			"user": user,
			"token_hash": _hash(token),
			"expires_on": add_days(now_datetime(), SESSION_DAYS),
			"device": (device or "")[:140],
		}
	).insert(ignore_permissions=True)
	return token


def current_customer() -> str:
	user = frappe.session.user
	customer = user != "Guest" and frappe.db.get_value("Customer", {"rx_user": user})
	if not customer:
		frappe.throw(_("Sign in to continue."), frappe.AuthenticationError)
	return customer


@contextmanager
def system_user():
	"""ERPNext checks staff roles deep inside a Sales Order, even with ignore_permissions.

	Wrap only the write itself, after every check on the signed-in person has passed.
	"""
	user, form_dict = frappe.session.user, frappe.local.form_dict
	frappe.set_user("Administrator")
	frappe.local.form_dict = form_dict
	try:
		yield
	finally:
		frappe.set_user(user)
		frappe.local.form_dict = form_dict


def delete_expired_sessions():
	frappe.db.delete("Rx Device Session", {"expires_on": ("<", now_datetime())})
