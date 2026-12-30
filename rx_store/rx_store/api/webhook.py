"""Calls from Razorpay and the courier. Each one proves who it is before anything is read."""

import hmac
from datetime import datetime

import frappe
from frappe.utils import get_datetime

from rx_store import orders, payments


@frappe.whitelist(allow_guest=True, methods=["POST"])
def razorpay():
	body = frappe.request.get_data()
	if not payments.verify_webhook(body, frappe.get_request_header("X-Razorpay-Signature") or ""):
		raise frappe.AuthenticationError
	event = frappe.parse_json(body.decode())
	if event.get("event") in ("payment.captured", "order.paid"):
		payments.accept(event["payload"]["payment"]["entity"])


@frappe.whitelist(allow_guest=True, methods=["POST"])
def courier():
	"""Made for Shiprocket's tracking webhook. Shiprocket refuses addresses that contain its own name."""
	secret = frappe.get_cached_doc("Rx Store Settings").get_password("courier_webhook_token", raise_exception=False)
	if not secret or not hmac.compare_digest(secret, frappe.get_request_header("x-api-key") or ""):
		raise frappe.AuthenticationError
	data = frappe.parse_json(frappe.request.get_data().decode())
	scans = data.get("scans") or []
	orders.update_shipment(
		str(data.get("awb") or ""),
		data.get("current_status") or data.get("shipment_status") or "",
		_time(data.get("current_timestamp")),
		(scans[-1].get("location") if scans and isinstance(scans[-1], dict) else "") or "",
	)


def _time(value):
	if not value:
		return None
	for pattern in ("%d %m %Y %H:%M:%S", "%d-%m-%Y %H:%M:%S"):
		try:
			return datetime.strptime(value, pattern)
		except ValueError:
			pass
	try:
		return get_datetime(value)
	except Exception:
		return None
