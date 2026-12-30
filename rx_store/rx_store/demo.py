"""Sample catalogue for trying the app: `bench --site <site> execute rx_store.demo.create`.

Brands, makers and prices are invented. It only runs when rx_store_test_mode is set in site_config.json.
"""

import frappe
from frappe.utils import add_days, nowdate

GROUPS = ["Diabetes", "Heart & BP", "Stomach Care", "Pain Relief", "Vitamins", "Skin Care"]

# composition, form, block substitution, uses, how to use, side effects, warnings
COMPOSITIONS = {
	"met": ("Metformin 500 mg SR", "Tablet", 0, "Type 2 diabetes", "Take with food, at the same time each day. Swallow whole.", "Nausea, loose stools, metallic taste", "Tell your doctor if you have kidney or liver disease."),
	"glim": ("Glimepiride 2 mg + Metformin 500 mg SR", "Tablet", 0, "Type 2 diabetes", "Take with the first main meal.", "Low blood sugar, nausea, headache", "Keep sugar or glucose with you in case of low blood sugar."),
	"telm": ("Telmisartan 40 mg", "Tablet", 0, "High blood pressure", "Take once a day, with or without food.", "Dizziness, back pain", "Do not use in pregnancy."),
	"ator": ("Atorvastatin 10 mg", "Tablet", 0, "High cholesterol", "Take once a day at the same time.", "Muscle pain, headache", "Report unexplained muscle pain to your doctor."),
	"pan": ("Pantoprazole 40 mg", "Tablet", 0, "Acidity and reflux", "Take 30 minutes before breakfast.", "Headache, loose stools", "Do not use for long periods without medical advice."),
	"levo": ("Levothyroxine 50 mcg", "Tablet", 1, "Underactive thyroid", "Take on an empty stomach, 30 minutes before breakfast.", "Palpitations if the dose is too high", "Do not change brand without asking your doctor."),
	"azi": ("Azithromycin 500 mg", "Tablet", 0, "Bacterial infections", "Finish the full course.", "Loose stools, stomach pain", "Does not work against viral infections."),
	"cefix": ("Cefixime 200 mg", "Tablet", 0, "Bacterial infections", "Finish the full course.", "Loose stools, rash", "Tell your doctor if you are allergic to penicillin."),
	"para": ("Paracetamol 500 mg", "Tablet", 0, "Fever and mild pain", "Leave at least 4 hours between doses.", "Rare at normal doses", "Do not take with other medicines that contain paracetamol."),
	"d3": ("Cholecalciferol 60000 IU", "Capsule", 0, "Vitamin D deficiency", "Usually once a week, with food.", "Rare at normal doses", "Do not exceed the advised dose."),
	"diclo": ("Diclofenac 1.16% gel", "Cream", 0, "Muscle and joint pain", "Apply a thin layer to the skin.", "Skin irritation", "Do not use on broken skin."),
}  # fmt: skip

# code, name, group, composition, schedule, maker, pack label, units, MRP, price, stock
ITEMS = [
	("RX-001", "Glucorin SR 500", "Diabetes", "met", "H", "Northline Pharma", "Strip of 10 tablets", 10, 48, 45, 120),
	("RX-002", "Metvia SR 500", "Diabetes", "met", "H", "Asha Generics", "Strip of 15 tablets", 15, 42, 24, 300),
	("RX-003", "Diaform SR 500", "Diabetes", "met", "H", "Kaveri Labs", "Strip of 10 tablets", 10, 30, 19, 200),
	("RX-004", "Glimstar M2", "Diabetes", "glim", "H", "Northline Pharma", "Strip of 15 tablets", 15, 186, 168, 90),
	("RX-005", "Glimeva M2", "Diabetes", "glim", "H", "Asha Generics", "Strip of 15 tablets", 15, 130, 69, 210),
	("RX-006", "Telmora 40", "Heart & BP", "telm", "H", "Northline Pharma", "Strip of 15 tablets", 15, 112, 101, 140),
	("RX-007", "Telsafe 40", "Heart & BP", "telm", "H", "Asha Generics", "Strip of 15 tablets", 15, 78, 41, 260),
	("RX-008", "Lipidor 10", "Heart & BP", "ator", "H", "Meridian Healthcare", "Strip of 15 tablets", 15, 146, 132, 80),
	("RX-009", "Atorwell 10", "Heart & BP", "ator", "H", "Kaveri Labs", "Strip of 10 tablets", 10, 60, 34, 220),
	("RX-010", "Pantaday 40", "Stomach Care", "pan", "H", "Meridian Healthcare", "Strip of 15 tablets", 15, 165, 149, 100),
	("RX-011", "Pancalm 40", "Stomach Care", "pan", "H", "Asha Generics", "Strip of 15 tablets", 15, 95, 48, 240),
	("RX-012", "Thyrobal 50", "Diabetes", "levo", "H", "Northline Pharma", "Bottle of 100 tablets", 100, 150, 138, 60),
	("RX-013", "Azivent 500", "Pain Relief", "azi", "H", "Meridian Healthcare", "Strip of 3 tablets", 3, 119, 107, 70),
	("RX-014", "Cefiron 200", "Pain Relief", "cefix", "H1", "Kaveri Labs", "Strip of 10 tablets", 10, 108, 72, 90),
	("RX-015", "Feverex 500", "Pain Relief", "para", "OTC", "Meridian Healthcare", "Strip of 15 tablets", 15, 20, 18, 400),
	("RX-016", "Paracure 500", "Pain Relief", "para", "OTC", "Asha Generics", "Strip of 15 tablets", 15, 15, 10, 500),
	("RX-017", "Sunvita D3 60K", "Vitamins", "d3", "OTC", "Northline Pharma", "Strip of 4 capsules", 4, 148, 129, 110),
	("RX-018", "D-Asha 60K", "Vitamins", "d3", "OTC", "Asha Generics", "Strip of 4 capsules", 4, 90, 52, 180),
	("RX-019", "Relivo Gel", "Pain Relief", "diclo", "OTC", "Kaveri Labs", "Tube of 30 g", 30, 95, 79, 130),
	("RX-020", "Dermasoft Moisturiser", "Skin Care", None, "OTC", "Meridian Healthcare", "Bottle of 100 ml", 100, 249, 212, 75),
]  # fmt: skip


def create():
	if not frappe.conf.get("rx_store_test_mode"):
		frappe.throw("Set rx_store_test_mode in site_config.json first. Never do this on a live site.")
	if frappe.db.exists("Item", "RX-001"):
		return add_services()
	company = frappe.db.get_value("Company", {}, "name") or _setup_company()
	abbr = frappe.db.get_value("Company", company, "abbr")
	warehouse = f"Stores - {abbr}"
	price_list = "Standard Selling"

	stock_settings = frappe.get_doc("Stock Settings")
	stock_settings.enable_serial_and_batch_no_for_item = 1
	stock_settings.auto_create_serial_and_batch_bundle_for_outward = 1
	stock_settings.pick_serial_and_batch_based_on = "Expiry"
	stock_settings.save(ignore_permissions=True)

	for g in GROUPS:
		_insert("Item Group", item_group_name=g, parent_item_group="All Item Groups", rx_show_in_app=1)
	comps = {}
	for key, (name, form, block, uses, how, side, warn) in COMPOSITIONS.items():
		comps[key] = _insert(
			"Rx Composition",
			composition=name, dosage_form=form, block_substitution=block, uses=uses, how_to_use=how,
			side_effects=side, warnings=warn,
		).name  # fmt: skip
	stock = []
	for code, name, group, comp, schedule, maker, pack, units, mrp, price, qty in ITEMS:
		_insert(
			"Item",
			item_code=code, item_name=name, item_group=group, stock_uom="Nos", is_stock_item=1, has_batch_no=1,
			has_expiry_date=1, valuation_rate=price * 0.6, rx_show_in_app=1, rx_composition=comps.get(comp),
			rx_schedule=schedule, rx_manufacturer=maker, rx_pack_label=pack, rx_units_per_pack=units, rx_mrp=mrp,
		)  # fmt: skip
		_insert("Item Price", item_code=code, price_list=price_list, selling=1, price_list_rate=price)
		batch = _insert("Batch", item=code, batch_id=f"{code}-A", expiry_date=add_days(nowdate(), 400))
		stock.append({"item_code": code, "qty": qty, "t_warehouse": warehouse, "basic_rate": price * 0.6, "batch_no": batch.name, "use_serial_batch_fields": 1})
	entry = frappe.get_doc(
		{"doctype": "Stock Entry", "stock_entry_type": "Material Receipt", "company": company, "items": stock}
	)
	entry.insert(ignore_permissions=True)
	entry.submit()

	for pin, city, state, days in (
		("560001", "Bengaluru", "Karnataka", 1),
		("400001", "Mumbai", "Maharashtra", 2),
		("110001", "New Delhi", "Delhi", 2),
	):
		_insert("Rx Serviceable Pincode", pincode=pin, city=city, state=state, delivery_days=days, cod_available=1, enabled=1)

	s = frappe.get_doc("Rx Store Settings")
	s.update(
		{
			"store_name": "Allright Pharmacy",
			"company": company,
			"warehouse": warehouse,
			"price_list": price_list,
			"customer_group": "Individual",
			"territory": "India" if frappe.db.exists("Territory", "India") else "All Territories",
			"delivery_fee": 49,
			"free_delivery_above": 499,
			"minimum_order": 0,
			"delivery_account": frappe.db.get_value(
				"Account", {"company": company, "root_type": "Income", "is_group": 0}, "name"
			),
			"max_packs_per_item": 20,
		}
	)
	s.save(ignore_permissions=True)
	add_services()


def add_services():
	"""Pretend payments, rewards, returns and a doctor."""
	if frappe.db.exists("Rx Coupon", "WELCOME100"):
		return
	s = frappe.get_doc("Rx Store Settings")
	abbr = frappe.db.get_value("Company", s.company, "abbr")
	returns = _insert("Warehouse", warehouse_name="Customer Returns", company=s.company).name
	bank = frappe.db.get_value("Account", {"company": s.company, "account_type": "Bank", "is_group": 1}) or f"Bank Accounts - {abbr}"
	account = _insert("Account", account_name="Online Payments", parent_account=bank, company=s.company, account_type="Bank")
	s.update(
		{
			"payment_gateway": "Test", "payment_account": account.name, "referral_welcome": 50, "referral_reward": 100,
			"wallet_max_percent": 50, "return_days": 15, "returns_warehouse": returns, "video_server": "https://meet.jit.si",
			"courier_webhook_token": "test-courier-token",
		}
	)  # fmt: skip
	s.save(ignore_permissions=True)
	_insert("Rx Coupon", code="WELCOME100", description="₹100 off your first order above ₹299", discount_type="Amount", discount=100, minimum_order=299, first_order_only=1, show_in_app=1, enabled=1, uses_per_customer=1)
	_insert("Rx Coupon", code="SAVE10", description="10% off, up to ₹75", discount_type="Percent", discount=10, max_discount=75, show_in_app=1, enabled=1, uses_per_customer=3)
	user = frappe.get_doc({"doctype": "User", "email": "doctor@demo.example.com", "first_name": "Demo", "last_name": "Doctor", "send_welcome_email": 0, "roles": [{"role": "Rx Doctor"}, {"role": "Item Manager"}]}).insert(ignore_permissions=True)
	days = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
	_insert("Rx Doctor", doctor_name="Dr Demo (sample)", user=user.name, enabled=1, registration_no="DEMO-0000", qualification="MBBS, MD (Medicine)", speciality="General physician", languages="English, Hindi", slot_minutes=30, availability=[{"day": d, "from_time": "10:00:00", "to_time": "13:00:00"} for d in days])
	frappe.db.commit()


def _insert(doctype, **values):
	return frappe.get_doc({"doctype": doctype, **values}).insert(ignore_permissions=True)


def _setup_company() -> str:
	from frappe.desk.page.setup_wizard.setup_wizard import setup_complete

	year = int(nowdate()[:4]) - (1 if nowdate()[5:] < "04-01" else 0)
	setup_complete(
		{
			"language": "English",
			"country": "India",
			"timezone": "Asia/Kolkata",
			"currency": "INR",
			"company_name": "Demo Pharmacy",
			"company_abbr": "DP",
			"chart_of_accounts": "Standard",
			"fy_start_date": f"{year}-04-01",
			"fy_end_date": f"{year + 1}-03-31",
			"setup_demo": 0,
		}
	)
	return "Demo Pharmacy"
