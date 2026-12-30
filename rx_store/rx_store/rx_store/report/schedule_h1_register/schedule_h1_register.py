import frappe
from frappe import _


def execute(filters=None):
	columns = [
		{"fieldname": "posting_date", "label": _("Date"), "fieldtype": "Date", "width": 100},
		{"fieldname": "delivery_note", "label": _("Delivery Note"), "fieldtype": "Link", "options": "Delivery Note", "width": 160},
		{"fieldname": "patient", "label": _("Patient"), "width": 160},
		{"fieldname": "doctor_name", "label": _("Prescriber"), "width": 160},
		{"fieldname": "doctor_registration_no", "label": _("Prescriber Reg. No"), "width": 130},
		{"fieldname": "item_name", "label": _("Medicine"), "width": 200},
		{"fieldname": "batch_no", "label": _("Batch"), "width": 120},
		{"fieldname": "qty", "label": _("Qty"), "fieldtype": "Float", "width": 80},
	]
	data = frappe.db.sql(
		"""SELECT dn.posting_date, dn.name AS delivery_note, IFNULL(so.rx_patient_name, dn.customer_name) AS patient,
			rx.doctor_name, rx.doctor_registration_no, d.item_name,
			IFNULL(b.batch_no, d.batch_no) AS batch_no, IFNULL(ABS(b.qty), d.stock_qty) AS qty
		FROM `tabDelivery Note Item` d
		JOIN `tabDelivery Note` dn ON dn.name = d.parent
		JOIN `tabItem` i ON i.name = d.item_code AND i.rx_schedule = 'H1'
		LEFT JOIN `tabSales Order` so ON so.name = d.against_sales_order
		LEFT JOIN `tabRx Prescription` rx ON rx.name = so.rx_prescription
		LEFT JOIN `tabSerial and Batch Entry` b ON b.parent = d.serial_and_batch_bundle
		WHERE dn.docstatus = 1 AND dn.is_return = 0
			AND dn.posting_date BETWEEN %(from_date)s AND %(to_date)s
		ORDER BY dn.posting_date, dn.name""",
		filters,
		as_dict=True,
	)
	return columns, data
