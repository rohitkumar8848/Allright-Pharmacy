"""Payments, rewards, returns, tracking, notifications and consultations, against real ERPNext documents."""

import hashlib
import hmac
import json
import secrets
from unittest.mock import patch

import frappe
from erpnext.selling.doctype.sales_order.sales_order import make_delivery_note
from frappe.utils import add_days, add_to_date, flt, now_datetime, nowdate

from rx_store import auth, consultations, notify, orders, payments, returns, review, rewards
from rx_store.api import account, consultation, order, prescription
from rx_store.tests.test_store import TestStore as Base


class Case(Base):
	"""Shares the set-up of TestStore without running its tests again."""

	def setUp(self):
		super().setUp()
		self.customer = auth.current_customer()

	def refresh_settings(self, **values):
		for k, v in values.items():
			frappe.db.set_single_value("Rx Store Settings", k, v)
		frappe.clear_document_cache("Rx Store Settings", "Rx Store Settings")

	def quote(self, items, **kw):
		return order.quote([{"item_code": c, "qty": q} for c, q in items], "560001", **kw)

	def buy(self, items, method="COD", **kw):
		extra = {k: kw[k] for k in ("coupon", "use_wallet") if k in kw}
		return self.place(items, total=self.quote(items, **extra)["total"], payment_method=method, **kw)

	def pay(self, name, payment_id=None):
		order.start_payment(name)
		return order.confirm_payment(name, payment_id or f"test_{secrets.token_hex(4)}", "test")

	def ship(self, name, deliver=False):
		frappe.set_user("Administrator")
		dn = make_delivery_note(name)
		dn.insert()
		dn.submit()
		if deliver:
			review.mark_delivered(name)
		self.as_customer()

	def titles(self):
		return [n["title"] for n in account.notifications()]


# Tests of the parent run in their own module.
for _name in [n for n in dir(Base) if n.startswith("test_")]:
	setattr(Case, _name, None)
del Base


class TestPayments(Case):
	def test_online_order_waits_for_payment_then_books_it(self):
		o = self.buy([("RX-016", 3)], "Online")
		self.assertEqual((o["status"], o["can_pay"]), ("Payment pending", True))
		frappe.set_user("Administrator")
		with self.assertRaisesRegex(frappe.ValidationError, "not paid"):
			frappe.get_doc("Sales Order", o["name"]).submit()
		self.as_customer()
		order.start_payment(o["name"])
		with self.assertRaisesRegex(frappe.ValidationError, "could not be verified"):
			order.confirm_payment(o["name"], "test_x", "wrong")
		o = self.pay(o["name"])
		self.assertEqual((o["status"], o["payment_status"]), ("Confirmed", "Paid"))
		self.assertEqual(frappe.db.get_value("Sales Order", o["name"], "advance_paid"), o["total"])

	def test_cancel_refunds_once(self):
		o = self.pay(self.buy([("RX-016", 1)], "Online")["name"])
		order.cancel(o["name"])
		frappe.set_user("Administrator")
		orders.release(frappe.get_doc("Sales Order", o["name"]), "again")
		refunds = frappe.get_all("Rx Refund", {"sales_order": o["name"]}, ["name", "amount"])
		self.assertEqual([r.amount for r in refunds], [o["total"]])
		payments.send_refund(refunds[0].name)
		self.assertEqual(frappe.db.get_value("Sales Order", o["name"], "rx_payment_status"), "Refunded")
		entries = frappe.get_all("Payment Entry", {"reference_no": ("like", "test_%"), "party": self.customer}, pluck="docstatus")
		self.assertEqual(entries, [2])

	def test_rejected_prescription_is_refunded(self):
		o = self.pay(self.buy([("RX-001", 1)], "Online", prescription=self.prescription())["name"])
		self.assertEqual(o["status"], "In review")
		self.pharmacist()
		review.reject(o["name"], "Not readable")
		self.assertEqual(frappe.db.get_value("Rx Refund", {"sales_order": o["name"]}, "amount"), o["total"])

	def test_pharmacist_cannot_approve_an_unpaid_order(self):
		o = self.buy([("RX-001", 1)], "Online", prescription=self.prescription())
		self.pharmacist()
		with self.assertRaisesRegex(frappe.ValidationError, "not paid"):
			review.approve(o["name"], "Dr A Rao", nowdate())

	def test_unpaid_order_expires_and_a_late_payment_goes_back(self):
		o = self.buy([("RX-016", 1)], "Online")
		order.start_payment(o["name"])
		frappe.db.set_value("Sales Order", o["name"], "creation", add_to_date(now_datetime(), hours=-1), update_modified=False)
		with patch.object(frappe.db, "commit"):
			orders.expire_unpaid()
		self.assertEqual(order.get(o["name"])["status"], "Cancelled")
		payments.mark_paid(o["name"], "test_late")
		self.assertEqual(frappe.db.get_value("Rx Refund", {"payment_id": "test_late"}, "amount"), o["total"])

	def razorpay(self):
		self.refresh_settings(payment_gateway="Razorpay", razorpay_key_id="rzp_test_x")
		s = frappe.get_doc("Rx Store Settings")
		s.update({"razorpay_key_secret": "key-secret", "razorpay_webhook_secret": "hook-secret"})
		s.save(ignore_permissions=True)

	def test_razorpay_signature_amount_and_refund(self):
		self.razorpay()
		sent = []

		def fake(method, url, json=None, auth=None, timeout=None):
			sent.append((method, url.removeprefix(payments.API + "/"), json))
			body = {
				"orders": {"id": "order_1"},
				"payments/pay_1": {"id": "pay_1", "order_id": "order_1", "status": "captured", "currency": "INR", "amount": 5900},
				"payments/pay_1/refunds": {"items": []},
				"payments/pay_1/refund": {"id": "rfnd_1"},
			}[sent[-1][1]]
			return frappe._dict(ok=True, json=lambda: body)

		with patch("rx_store.payments.requests.request", fake):
			o = self.buy([("RX-016", 1)], "Online")
			self.assertEqual(order.start_payment(o["name"])["amount"], 5900)
			with self.assertRaisesRegex(frappe.ValidationError, "could not be verified"):
				order.confirm_payment(o["name"], "pay_1", "bad")
			good = hmac.new(b"key-secret", b"order_1|pay_1", hashlib.sha256).hexdigest()
			self.assertEqual(order.confirm_payment(o["name"], "pay_1", good)["status"], "Confirmed")
			order.cancel(o["name"])
			payments.send_refund(frappe.db.get_value("Rx Refund", {"payment_id": "pay_1"}))
		self.assertEqual(sent[-1][2]["amount"], 5900)

		body = json.dumps({"event": "payment.captured"}).encode()
		self.assertTrue(payments.verify_webhook(body, hmac.new(b"hook-secret", body, hashlib.sha256).hexdigest()))
		self.assertFalse(payments.verify_webhook(body, "0" * 64))

	def test_wrong_amount_does_not_pay_an_order(self):
		o = self.buy([("RX-016", 1)], "Online")
		frappe.db.set_value("Sales Order", o["name"], "rx_gateway_order", "order_9")
		payments.accept({"id": "pay_9", "order_id": "order_9", "status": "captured", "currency": "INR", "amount": 100})
		self.assertEqual(order.get(o["name"])["status"], "Payment pending")

	def test_test_gateway_is_off_outside_test_mode(self):
		with patch("rx_store.payments.test_mode", return_value=False):
			self.assertFalse(self.quote([("RX-016", 1)])["online_available"])


class TestRewards(Case):
	def test_coupon_rules(self):
		q = self.quote([("RX-020", 2)], coupon="welcome100")
		self.assertEqual((q["coupon_discount"], q["total"]), (100, 373))
		self.assertIn("Add ₹87 more", self.quote([("RX-020", 1)], coupon="WELCOME100")["coupon_error"])
		self.assertIn("not valid", self.quote([("RX-020", 2)], coupon="NOPE")["coupon_error"])
		o = self.buy([("RX-020", 2)], coupon="WELCOME100")
		self.assertEqual((o["total"], o["coupon_discount"]), (373, 100))
		self.assertIn("first order", self.quote([("RX-020", 2)], coupon="WELCOME100")["coupon_error"])
		order.cancel(o["name"])
		self.assertEqual(self.quote([("RX-020", 2)], coupon="WELCOME100")["coupon_error"], "")

	def test_percent_coupon_has_a_cap(self):
		self.assertEqual(self.quote([("RX-020", 1)], coupon="SAVE10")["coupon_discount"], 21.2)
		self.assertEqual(self.quote([("RX-020", 5)], coupon="SAVE10")["coupon_discount"], 75)

	def test_referral_rewards_both_once(self):
		code = account.wallet()["code"]
		with self.assertRaisesRegex(frappe.ValidationError, "not valid"):
			account.use_referral(code)
		me, customer = self.user, self.customer
		frappe.set_user("Administrator")
		self.user, _new = auth.get_or_create_customer("7" + self.mobile[1:])
		self.as_customer()
		self.address = account.save_address("Home", "2 MG Road", "Bengaluru", "Karnataka", "560001", self.mobile)
		self.assertEqual(account.use_referral(code)["balance"], 50)
		with self.assertRaisesRegex(frappe.ValidationError, "already used"):
			account.use_referral(code)
		o = self.buy([("RX-020", 1)], use_wallet=True)
		self.assertEqual((o["wallet_used"], account.wallet()["balance"]), (50, 0))
		self.assertEqual(rewards.balance(customer), 0)
		self.ship(o["name"], deliver=True)
		self.assertEqual(rewards.balance(customer), 100)
		frappe.set_user(me)
		self.assertIn("You earned ₹100", self.titles())

	def test_cancelled_order_gives_credit_back(self):
		rewards.add_entry(self.customer, 40, "Manual", secrets.token_hex(4))
		o = self.buy([("RX-016", 5)], use_wallet=True)
		self.assertEqual(o["wallet_used"], 25)  # at most half of ₹50
		order.cancel(o["name"])
		self.assertEqual(rewards.balance(self.customer), 40)


class TestDelivery(Case):
	def test_return_moves_stock_and_refunds_a_fair_share(self):
		o = self.pay(self.buy([("RX-020", 2), ("RX-016", 2)], "Online", coupon="WELCOME100")["name"])
		self.assertEqual(o["returnable"], {})
		self.ship(o["name"], deliver=True)
		o = order.request_return(o["name"], {"RX-020": 1}, "Bottle leaked")
		self.assertEqual(o["returnable"], {"RX-020": 1, "RX-016": 2})
		with self.assertRaisesRegex(frappe.ValidationError, "no longer be returned"):
			order.request_return(o["name"], {"RX-020": 2}, "Bottle leaked")
		# ₹344 paid for ₹444 of goods, and ₹212 of them come back
		self.assertEqual(o["returns"][0]["refund_amount"], round(212 / 444 * 344, 2))

		frappe.set_user("Administrator")
		name = o["returns"][0]["name"]
		with self.assertRaises(frappe.ValidationError):
			returns.receive(name)
		returns.decide(name, 1)
		returns.receive(name)
		shelf = frappe.db.get_single_value("Rx Store Settings", "returns_warehouse")
		self.assertGreaterEqual(flt(frappe.db.get_value("Bin", {"item_code": "RX-020", "warehouse": shelf}, "actual_qty")), 1)
		r = frappe.get_all("Rx Refund", {"sales_order": o["name"]}, ["name", "method", "amount"])
		self.assertEqual([(x.method, x.amount) for x in r], [("Gateway", o["returns"][0]["refund_amount"])])
		payments.send_refund(r[0].name)
		self.as_customer()
		o = order.get(o["name"])
		self.assertEqual((o["status"], o["payment_status"], o["returns"][0]["status"]), ("Delivered", "Paid", "Received"))

	def test_cash_return_needs_upi_and_the_window(self):
		o = self.buy([("RX-016", 1)])
		self.ship(o["name"], deliver=True)
		with self.assertRaisesRegex(frappe.ValidationError, "UPI"):
			order.request_return(o["name"], {"RX-016": 1}, "Wrong item")
		frappe.db.set_value("Sales Order", o["name"], "rx_delivered_on", add_days(nowdate(), -16))
		with self.assertRaisesRegex(frappe.ValidationError, "no longer be returned"):
			order.request_return(o["name"], {"RX-016": 1}, "Wrong item", "asha@upi")

	def test_courier_updates_move_the_order(self):
		o = self.buy([("RX-016", 1)])
		self.ship(o["name"])
		frappe.set_user("Administrator")
		awb = secrets.token_hex(6)
		orders.add_tracking(o["name"], "Test Courier", awb, "https://example.com/t")
		orders.update_shipment(awb, "OUT FOR DELIVERY", "2026-12-30 09:00:00", "Bengaluru")
		orders.update_shipment(awb, "OUT FOR DELIVERY", "2026-12-30 09:00:00", "Bengaluru")
		self.as_customer()
		s = order.get(o["name"])["shipments"][0]
		self.assertEqual((s["status"], len(s["events"])), ("Out for delivery", 1))
		orders.update_shipment(awb, "DELIVERED", "2026-12-30 12:00:00")
		self.assertEqual(order.get(o["name"])["status"], "Delivered")
		self.assertEqual(self.titles()[:4].count("Order delivered"), 1)
		orders.update_shipment("unknown", "DELIVERED")

	def test_refill_reminder(self):
		o = self.buy([("RX-016", 1)])
		self.assertEqual(order.set_refill(o["name"], 30)["refill_days"], 30)
		frappe.db.set_value("Rx Refill", {"sales_order": o["name"]}, "next_on", nowdate())
		notify.send_refill_reminders()
		notify.send_refill_reminders()
		self.assertEqual(self.titles().count("Time to refill?"), 1)
		self.assertEqual(order.set_refill(o["name"], 0)["refill_days"], 0)

	def test_push_goes_to_signed_in_phones_and_never_names_a_medicine(self):
		self.buy([("RX-016", 1)])
		frappe.get_doc({"doctype": "Rx Device Session", "user": self.user, "token_hash": secrets.token_hex(8), "expires_on": add_days(nowdate(), 5), "push_token": "phone-1"}).insert(ignore_permissions=True)
		name = frappe.get_all("Rx Notification", {"customer": self.customer}, pluck="name", limit=1)[0]
		with (
			patch("rx_store.notify._service_account", return_value={"project_id": "p"}),
			patch("rx_store.notify._access_token", return_value="t"),
			patch("rx_store.notify.requests.post", return_value=frappe._dict(ok=False, status_code=404)) as post,
		):
			notify.push(name)
			notify.push(name)
		self.assertEqual(post.call_count, 1)
		self.assertNotIn("Paracure", json.dumps(post.call_args.kwargs["json"]))
		self.assertFalse(frappe.db.get_value("Rx Device Session", {"user": self.user}, "push_token"))


class TestConsultations(Case):
	def setUp(self):
		super().setUp()
		self.doctor = consultation.doctors()[0]

	def book(self, slot=0, **kw):
		args = {"patient_name": "Test Patient", "age": 50, "gender": "Female", "symptoms": "High sugar", "consent": True}
		return consultation.book(self.doctor["name"], consultation.doctors()[0]["slots"][slot], **{**args, **kw})

	def test_slot_is_taken_once_and_consent_is_needed(self):
		with self.assertRaisesRegex(frappe.ValidationError, "Agree"):
			self.book(consent=False)
		slot = self.doctor["slots"][0]
		c = self.book()
		self.assertNotIn(slot, consultation.doctors()[0]["slots"])
		with self.assertRaisesRegex(frappe.ValidationError, "just taken"):
			consultation.book(self.doctor["name"], slot, "B", 30, "Male", "Cough", True)
		consultation.cancel(c["name"])
		self.assertIn(slot, consultation.doctors()[0]["slots"])

	def test_doctor_prescribes_and_the_customer_orders_with_it(self):
		c = self.book()
		self.assertTrue(c["video_url"].startswith("https://meet.jit.si/rx-"))
		doc = frappe.get_doc("Rx Consultation", c["name"])
		with self.assertRaises(frappe.PermissionError):
			consultations.complete(c["name"])
		frappe.set_user("doctor@demo.example.com")
		self.assertIn(c["name"], frappe.get_list("Rx Consultation", pluck="name"))
		comp = frappe.db.get_value("Rx Composition", {"composition": "Metformin 500 mg SR"})
		doc.reload()
		doc.append("medicines", {"composition": comp, "dosage": "1-0-1", "days": 30})
		doc.save()
		with self.assertRaisesRegex(frappe.ValidationError, "diagnosis"):
			consultations.complete(c["name"])
		frappe.db.set_value("Rx Consultation", c["name"], "diagnosis", "Type 2 diabetes")
		consultations.complete(c["name"])

		self.as_customer()
		c = consultation.get(c["name"])
		self.assertEqual((c["status"], c["video_url"], c["medicines"][0]["medicine"]), ("Completed", "", "Metformin 500 mg SR"))
		self.assertEqual(prescription.mine()[0]["consultation"], c["name"])
		o = self.buy([("RX-002", 2)], prescription=c["prescription"])
		self.pharmacist()
		self.assertEqual(consultations.prescribed(c["prescription"])["medicines"][0]["days"], 30)
		review.approve(o["name"], "Dr Demo", nowdate())
		self.as_customer()
		self.assertEqual(order.get(o["name"])["status"], "Confirmed")

	def test_another_doctor_sees_nothing(self):
		c = self.book()
		frappe.set_user("Administrator")
		other = frappe.get_doc({"doctype": "User", "email": f"{secrets.token_hex(4)}@example.com", "first_name": "Other", "send_welcome_email": 0, "roles": [{"role": "Rx Doctor"}]}).insert()
		frappe.set_user(other.name)
		self.assertEqual(frappe.get_list("Rx Consultation", pluck="name"), [])
		self.assertFalse(frappe.has_permission("Rx Consultation", "read", c["name"]))
