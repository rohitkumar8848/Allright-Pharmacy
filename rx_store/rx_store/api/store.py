import frappe
from frappe import _
from frappe.rate_limiter import rate_limit

from rx_store import auth, catalog


@frappe.whitelist(allow_guest=True, methods=["GET"])
def home():
	s = catalog.settings()
	return {
		"store": {
			"name": s.store_name,
			"support_phone": s.support_phone or "",
			"support_email": s.support_email or "",
			"licences": s.drug_licence_numbers or "",
			"pharmacist": s.pharmacist_details or "",
			"free_delivery_above": s.free_delivery_above,
			"app_link": s.app_link or "",
			"consultations": bool(frappe.db.exists("Rx Doctor", {"enabled": 1})),
		},
		"categories": frappe.get_all("Item Group", {"rx_show_in_app": 1}, pluck="name", order_by="lft"),
		# Draft Indian rules would limit advertising of prescription medicines, so only OTC products are promoted here.
		"featured": catalog.find_items("AND i.rx_schedule = 'OTC'", limit=8),
		"buy_again": _buy_again(),
		"unread": _unread(),
	}


def _unread() -> int:
	customer = frappe.session.user != "Guest" and frappe.db.get_value("Customer", {"rx_user": frappe.session.user})
	return frappe.db.count("Rx Notification", {"customer": customer, "is_read": 0}) if customer else 0


def _buy_again():
	customer = frappe.session.user != "Guest" and frappe.db.get_value("Customer", {"rx_user": frappe.session.user})
	if not customer:
		return []
	codes = frappe.db.sql_list(
		"""SELECT d.item_code FROM `tabSales Order Item` d JOIN `tabSales Order` o ON o.name = d.parent
		WHERE o.customer = %s AND o.rx_app_order = 1 AND o.docstatus = 1
		GROUP BY d.item_code ORDER BY MAX(o.creation) DESC LIMIT 10""",
		customer,
	)
	return catalog.find_items("AND i.name IN %(codes)s", {"codes": codes}, limit=10) if codes else []


@frappe.whitelist(allow_guest=True, methods=["GET"])
@rate_limit(limit=600, seconds=600)
def search(q: str = "", category: str | None = None, start: int = 0):
	where, values = "", {}
	for n, word in enumerate(q.strip()[:80].split()[:6]):
		escaped = word.replace("\\", "\\\\").replace("%", r"\%").replace("_", r"\_")
		values[f"w{n}"] = f"%{escaped}%"
		where += f" AND CONCAT_WS(' ', i.item_name, c.composition, i.rx_manufacturer) LIKE %(w{n})s"
	if category:
		where += " AND i.item_group = %(category)s"
		values["category"] = category
	order = "i.item_name"
	if values.get("w0"):
		values["first"] = values["w0"][1:]
		order = "i.item_name NOT LIKE %(first)s, i.item_name"
	return catalog.find_items(where, values, order, start=max(int(start), 0))


@frappe.whitelist(allow_guest=True, methods=["GET"])
def product(item_code: str):
	p = catalog.get_product(item_code)
	if not p:
		frappe.throw(_("This product is not available."), frappe.DoesNotExistError)
	info = {}
	if p["composition_id"]:
		info = frappe.db.get_value(
			"Rx Composition", p["composition_id"], ["uses", "how_to_use", "side_effects", "warnings"], as_dict=True
		)
	return {"product": p, "info": info, "substitutes": catalog.get_substitutes(p)}
