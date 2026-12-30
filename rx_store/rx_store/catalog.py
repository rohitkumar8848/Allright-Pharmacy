"""Reads products, prices, stock and substitutes out of ERPNext."""

import frappe
from erpnext.stock.doctype.serial_and_batch_bundle.serial_and_batch_bundle import get_auto_batch_nos
from frappe.utils import flt, nowdate

PRESCRIPTION_SCHEDULES = ("G", "H", "H1")

FIELDS = """
	i.name AS item_code, i.item_name, i.item_group, i.image, i.has_batch_no, i.stock_uom,
	i.rx_composition, i.rx_schedule, i.rx_manufacturer, i.rx_pack_label, i.rx_units_per_pack, i.rx_mrp,
	c.composition, c.dosage_form, c.block_substitution
"""


def settings():
	return frappe.get_cached_doc("Rx Store Settings")


def find_items(where: str = "", values: dict | None = None, order: str = "i.item_name", start=0, limit=20):
	"""`where` and `order` are always literals from this app. User input goes in `values`."""
	rows = frappe.db.sql(
		f"""SELECT {FIELDS} FROM `tabItem` i LEFT JOIN `tabRx Composition` c ON c.name = i.rx_composition
		WHERE i.disabled = 0 AND i.is_sales_item = 1 AND i.has_variants = 0 AND i.rx_show_in_app = 1
			AND IFNULL(i.rx_schedule, '') IN ('OTC', 'G', 'H', 'H1') {where}
		ORDER BY {order} LIMIT %(limit)s OFFSET %(start)s""",
		{**(values or {}), "limit": int(limit), "start": int(start)},
		as_dict=True,
	)
	return to_products(rows)


def get_prices(codes: list[str]) -> dict[str, float]:
	if not codes:
		return {}
	rows = frappe.db.sql(
		"""SELECT p.item_code, p.price_list_rate FROM `tabItem Price` p JOIN `tabItem` i ON i.name = p.item_code
		WHERE p.price_list = %(pl)s AND p.selling = 1 AND p.item_code IN %(codes)s
			AND IFNULL(p.customer, '') = '' AND IFNULL(p.batch_no, '') = ''
			AND IFNULL(p.uom, i.stock_uom) IN ('', i.stock_uom)
			AND IFNULL(p.valid_from, '2000-01-01') <= %(today)s AND IFNULL(p.valid_upto, '2500-12-31') >= %(today)s
		ORDER BY p.valid_from""",
		{"pl": settings().price_list, "codes": codes, "today": nowdate()},
	)
	return {code: flt(rate) for code, rate in rows}


def sellable_qty(item_code: str, warehouse: str | None = None) -> float:
	"""Stock that can be promised: on hand, not expired and not already reserved for an order."""
	warehouse = warehouse or settings().warehouse
	bin_ = frappe.db.get_value(
		"Bin", {"item_code": item_code, "warehouse": warehouse}, ["actual_qty", "reserved_qty"], as_dict=True
	)
	if not bin_:
		return 0
	on_hand = flt(bin_.actual_qty)
	if frappe.get_cached_value("Item", item_code, "has_batch_no"):
		# Leaves out expired batches. The public get_batch_qty needs a staff role, which customers do not have.
		batches = get_auto_batch_nos(frappe._dict(item_code=item_code, warehouse=warehouse)) or []
		on_hand = min(on_hand, sum(flt(b.qty) for b in batches))
	return max(on_hand - flt(bin_.reserved_qty), 0)


def to_products(rows) -> list[dict]:
	prices = get_prices([r.item_code for r in rows])
	out = []
	for r in rows:
		price = prices.get(r.item_code)
		if not price:
			continue  # no selling price means it is not on sale
		mrp = max(flt(r.rx_mrp), price)
		units = flt(r.rx_units_per_pack) or 1
		out.append(
			{
				"item_code": r.item_code,
				"name": r.item_name,
				"category": r.item_group,
				"image": r.image if (r.image or "").startswith(("/files/", "https://")) else None,
				"manufacturer": r.rx_manufacturer or "",
				"composition": r.composition or "",
				"composition_id": r.rx_composition,
				"form": r.dosage_form or "",
				"pack": r.rx_pack_label or r.stock_uom,
				"units": units,
				"price": price,
				"mrp": mrp,
				"unit_price": round(price / units, 2),
				"discount": round((mrp - price) / mrp * 100),
				"rx_required": r.rx_schedule in PRESCRIPTION_SCHEDULES,
				"substitutable": bool(r.rx_composition and not r.block_substitution),
				"in_stock": sellable_qty(r.item_code) >= 1,
			}
		)
	return out


def get_product(item_code: str) -> dict | None:
	found = find_items("AND i.name = %(code)s", {"code": item_code}, limit=1)
	return found[0] if found else None


def get_substitutes(product: dict) -> list[dict]:
	"""Same salts, strength and form, cheaper per unit, and in stock. Cheapest first."""
	if not product["substitutable"]:
		return []
	same = find_items(
		"AND i.rx_composition = %(comp)s AND i.name != %(code)s",
		{"comp": product["composition_id"], "code": product["item_code"]},
		limit=50,
	)
	unit = product["price"] / product["units"]
	out = []
	for s in same:
		s_unit = s["price"] / s["units"]
		if s["in_stock"] and s_unit < unit:
			s["saving"] = round((unit - s_unit) / unit * 100)
			out.append((s_unit, s))
	return [s for _unit, s in sorted(out, key=lambda x: x[0])]
