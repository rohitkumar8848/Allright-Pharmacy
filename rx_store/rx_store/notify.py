"""Messages to customers: always in the app's inbox, and as a push when Firebase is set up.

Texts show on a locked phone, so they never name a medicine or a condition.
"""

import json

import frappe
import requests
from frappe import _
from frappe.utils import add_days, add_to_date, now_datetime, nowdate


def notify(customer: str, title: str, body: str = "", screen: str = "", reference: str = ""):
	name = (
		frappe.get_doc(
			{
				"doctype": "Rx Notification",
				"customer": customer,
				"title": title,
				"body": body,
				"screen": screen,
				"reference": reference,
			}
		)
		.insert(ignore_permissions=True)
		.name
	)
	if _service_account():
		frappe.enqueue("rx_store.notify.push", queue="short", enqueue_after_commit=True, notification=name)


def _service_account() -> dict | None:
	settings = frappe.get_cached_doc("Rx Store Settings")
	raw = settings.get_password("firebase_service_account", raise_exception=False)
	return json.loads(raw) if raw else None


def _access_token(account: dict) -> str:
	from google.auth.transport.requests import Request
	from google.oauth2 import service_account

	token = frappe.cache().get_value("rx_fcm_token", expires=True)
	if not token:
		credentials = service_account.Credentials.from_service_account_info(
			account, scopes=["https://www.googleapis.com/auth/firebase.messaging"]
		)
		credentials.refresh(Request())
		token = credentials.token
		frappe.cache().set_value("rx_fcm_token", token, expires_in_sec=3000)
	return token


def push(notification: str):
	account = _service_account()
	n = frappe.get_doc("Rx Notification", notification, for_update=True)
	if not account or n.pushed:
		return
	user = frappe.db.get_value("Customer", n.customer, "rx_user")
	devices = frappe.get_all(
		"Rx Device Session",
		{"user": user or "-", "push_token": ("is", "set"), "expires_on": (">", now_datetime())},
		["name", "push_token"],
	)
	if devices:
		token = _access_token(account)
	for d in devices:
		r = requests.post(
			f"https://fcm.googleapis.com/v1/projects/{account['project_id']}/messages:send",
			headers={"Authorization": f"Bearer {token}"},
			json={
				"message": {
					"token": d.push_token,
					"notification": {"title": n.title, "body": n.body or ""},
					"data": {"screen": n.screen or "", "reference": n.reference or ""},
				}
			},
			timeout=15,
		)
		if r.status_code == 404:  # the app was removed from that phone
			frappe.db.set_value("Rx Device Session", d.name, "push_token", None)
		elif not r.ok:
			frappe.log_error("Push notification failed", r.text[:2000])
	n.db_set("pushed", 1)


def push_pending():
	"""Picks up messages whose background job was lost."""
	if not _service_account():
		return
	now = now_datetime()
	for name in frappe.get_all(
		"Rx Notification",
		{"pushed": 0, "creation": ("between", [add_to_date(now, hours=-6), add_to_date(now, minutes=-5)])},
		pluck="name",
		limit=200,
	):
		try:
			push(name)
			frappe.db.commit()
		except Exception:
			frappe.db.rollback()
			frappe.log_error("Push notification failed")


def send_refill_reminders():
	for r in frappe.get_all("Rx Refill", {"next_on": ("<=", nowdate())}, "*"):
		notify(
			r.customer,
			_("Time to refill?"),
			_("Your regular order may be running out. Tap to order again."),
			"order",
			r.sales_order,
		)
		frappe.db.set_value("Rx Refill", r.name, "next_on", add_days(nowdate(), r.every_days))
