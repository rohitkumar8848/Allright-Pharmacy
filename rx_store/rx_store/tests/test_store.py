"""Runs the app's API against real ERPNext documents. Needs rx_store_test_mode on a test site."""

import secrets
import unittest

import frappe
from erpnext.selling.doctype.sales_order.sales_order import make_delivery_note
from frappe.utils import add_days, nowdate

from rx_store import auth, catalog, demo, review
from rx_store.api import account, order, store


class TestStore(unittest.TestCase):
	@classmethod
	def setUpClass(cls):
		demo.create()

	def setUp(self):
		frappe.set_user("Administrator")
		self.mobile = "9" + "".join(secrets.choice("0123456789") for _ in range(9))
		self.user, _new = auth.get_or_create_customer(self.mobile)
		self.as_customer()
		self.address = account.save_address("Home", "1 MG Road", "Bengaluru", "Karnataka", "560001", self.mobile)

	def tearDown(self):
		frappe.set_user("Administrator")
		frappe.db.rollback()

	def as_customer(self):
		frappe.set_user(self.user)

	def pharmacist(self):
		frappe.set_user("Administrator")
		email = "pharmacist@example.com"
		if not frappe.db.exists("User", email):
			frappe.get_doc(
				{"doctype": "User", "email": email, "first_name": "Pharmacist", "send_welcome_email": 0, "roles": [{"role": "Rx Pharmacist"}]}
			).insert()
		frappe.set_user(email)

	def prescription(self):
		rx = frappe.get_doc(
			{
				"doctype": "Rx Prescription",
				"customer": auth.current_customer(),
				"patient_name": "Test Patient",
				"files": [{"file": "/private/files/x.jpg"}],
			}
		)
		rx.flags.ignore_links = True
		return rx.insert(ignore_permissions=True).name

	def place(self, items, total=None, **kw):
		items = [{"item_code": c, "qty": q} for c, q in items]
		total = order.quote(items, "560001")["total"] if total is None else total
		args = {"address": self.address["name"], "patient_name": "Test Patient", "request_id": secrets.token_hex(16)}
		return order.place(items=items, expected_total=total, **{**args, **kw})

	# Substitutes

	def test_substitutes_match_composition_and_rank_by_unit_price(self):
		found = store.product("RX-001")["substitutes"]
		self.assertEqual([p["item_code"] for p in found], ["RX-002", "RX-003"])  # 1.60 and 1.90 against 4.50
		self.assertEqual(found[0]["saving"], 64)

	def test_blocked_composition_has_no_substitutes(self):
		self.assertEqual(store.product("RX-012")["substitutes"], [])

	def test_out_of_stock_item_is_not_a_substitute(self):
		frappe.db.set_value("Bin", {"item_code": "RX-002"}, "actual_qty", 0)
		self.assertEqual([p["item_code"] for p in store.product("RX-001")["substitutes"]], ["RX-003"])

	def test_expired_batch_is_not_sellable(self):
		self.assertGreater(catalog.sellable_qty("RX-002"), 0)
		frappe.db.set_value("Batch", "RX-002-A", "expiry_date", add_days(nowdate(), -1))
		self.assertEqual(catalog.sellable_qty("RX-002"), 0)

	# Catalogue

	def test_search_by_salt_and_brand(self):
		self.assertEqual(len(store.search("telmisartan")), 2)
		self.assertEqual(store.search("glucorin")[0]["item_code"], "RX-001")
		self.assertEqual(store.search("_"), [])

	def test_schedule_x_is_never_sold(self):
		frappe.db.set_value("Item", "RX-015", "rx_schedule", "X")
		self.assertIsNone(catalog.get_product("RX-015"))
		self.assertTrue(order.quote([{"item_code": "RX-015", "qty": 1}])["problems"])

	def test_home_only_promotes_otc(self):
		self.assertFalse([p for p in store.home()["featured"] if p["rx_required"]])

	# Orders

	def test_otc_order_is_confirmed_and_reserves_stock(self):
		before = catalog.sellable_qty("RX-016")
		o = self.place([("RX-016", 3)])
		self.assertEqual((o["status"], o["total"], o["delivery_fee"]), ("Confirmed", 79, 49))
		self.assertEqual(catalog.sellable_qty("RX-016"), before - 3)
		self.assertEqual(order.cancel(o["name"])["status"], "Cancelled")
		self.assertEqual(catalog.sellable_qty("RX-016"), before)

	def test_free_delivery_threshold(self):
		self.assertEqual(self.place([("RX-020", 3)])["total"], 636)

	def test_rx_order_needs_prescription_then_pharmacist(self):
		with self.assertRaisesRegex(frappe.ValidationError, "prescription"):
			self.place([("RX-001", 1)])
		o = self.place([("RX-001", 1)], prescription=self.prescription())
		self.assertEqual(o["status"], "In review")

		with self.assertRaises(frappe.PermissionError):
			review.approve(o["name"], "Dr Self", nowdate())
		frappe.set_user("Administrator")
		with self.assertRaisesRegex(frappe.ValidationError, "pharmacist must approve"):
			frappe.get_doc("Sales Order", o["name"]).submit()
		so = frappe.get_doc("Sales Order", o["name"])
		so.rx_review_status = "Approved"
		with self.assertRaisesRegex(frappe.ValidationError, "prescription review"):
			so.save()

		self.pharmacist()
		review.approve(o["name"], "Dr A Rao", nowdate(), "KMC 1234")
		self.as_customer()
		self.assertEqual(order.get(o["name"])["status"], "Confirmed")

	def test_reject_shows_reason(self):
		o = self.place([("RX-001", 1)], prescription=self.prescription())
		self.pharmacist()
		review.reject(o["name"], "The photo is not readable")
		self.as_customer()
		o = order.get(o["name"])
		self.assertEqual((o["status"], o["reason"]), ("Rejected", "The photo is not readable"))

	def test_expired_prescription_is_refused(self):
		rx = self.prescription()
		frappe.db.set_value("Rx Prescription", rx, "valid_till", add_days(nowdate(), -1))
		with self.assertRaisesRegex(frappe.ValidationError, "no longer be used"):
			self.place([("RX-001", 1)], prescription=rx)

	def test_ship_deliver_and_h1_register(self):
		o = self.place([("RX-014", 2)], prescription=self.prescription())
		self.pharmacist()
		review.approve(o["name"], "Dr A Rao", nowdate(), "KMC 1234")
		frappe.set_user("Administrator")
		dn = make_delivery_note(o["name"])
		dn.insert()
		dn.submit()
		from rx_store.rx_store.report.schedule_h1_register.schedule_h1_register import execute

		rows = [r for r in execute({"from_date": nowdate(), "to_date": nowdate()})[1] if r.delivery_note == dn.name]
		self.assertEqual([(r.patient, r.doctor_name, r.batch_no, r.qty) for r in rows], [("Test Patient", "Dr A Rao", "RX-014-A", 2)])
		self.as_customer()
		self.assertEqual(order.get(o["name"])["status"], "Shipped")
		with self.assertRaises(frappe.ValidationError):
			order.cancel(o["name"])
		frappe.set_user("Administrator")
		review.mark_delivered(o["name"])
		self.as_customer()
		self.assertEqual(order.get(o["name"])["status"], "Delivered")

	def test_changed_price_is_refused(self):
		with self.assertRaisesRegex(frappe.ValidationError, "Prices have changed"):
			self.place([("RX-016", 1)], total=1)

	def test_too_many_packs_is_refused(self):
		with self.assertRaisesRegex(frappe.ValidationError, "At most 20"):
			self.place([("RX-016", 21)])

	def test_retry_returns_the_same_order(self):
		rid = secrets.token_hex(16)
		a = self.place([("RX-016", 1)], request_id=rid)
		b = self.place([("RX-016", 1)], request_id=rid)
		self.assertEqual(a["name"], b["name"])

	def test_customers_cannot_see_each_other(self):
		o = self.place([("RX-016", 1)])
		rx = self.prescription()
		frappe.set_user("Administrator")
		other, _new = auth.get_or_create_customer("8" + self.mobile[1:])
		frappe.set_user(other)
		with self.assertRaises(frappe.DoesNotExistError):
			order.get(o["name"])
		with self.assertRaises(frappe.DoesNotExistError):
			account.delete_address(self.address["name"])
		mine = account.save_address("Home", "2 MG Road", "Bengaluru", "Karnataka", "560001", self.mobile)
		with self.assertRaises(frappe.DoesNotExistError):
			self.place([("RX-001", 1)], prescription=rx, address=mine["name"])

	# Sign-in

	def test_otp_is_single_use_and_limited(self):
		frappe.set_user("Administrator")
		code = auth.send_otp(self.mobile)["test_code"]
		auth.check_otp(self.mobile, code)
		with self.assertRaises(frappe.ValidationError):
			auth.check_otp(self.mobile, code)
		code = auth.send_otp(self.mobile)["test_code"]
		wrong = "000000" if code != "000000" else "111111"
		for _i in range(auth.OTP_ATTEMPTS):
			with self.assertRaises(frappe.ValidationError):
				auth.check_otp(self.mobile, wrong)
		with self.assertRaises(frappe.RateLimitExceededError):
			auth.check_otp(self.mobile, code)

	def test_delete_account_waits_for_open_orders(self):
		o = self.place([("RX-016", 1)])
		with self.assertRaisesRegex(frappe.ValidationError, "in progress"):
			account.delete_account()
		order.cancel(o["name"])
		account.delete_account()
		self.assertFalse(frappe.db.get_value("User", self.user, "enabled"))
		self.assertFalse(frappe.db.exists("Customer", {"rx_mobile": self.mobile}))
