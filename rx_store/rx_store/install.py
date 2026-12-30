import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

SCHEDULES = "OTC\nG\nH\nH1\nX"


def after_install():
	setup()


def after_migrate():
	setup()


def setup():
	for role in ("Rx Pharmacist", "Rx Doctor"):
		if not frappe.db.exists("Role", role):
			frappe.get_doc({"doctype": "Role", "role_name": role, "desk_access": 1}).insert(ignore_permissions=True)
	create_custom_fields(get_custom_fields(), update=True)


def get_custom_fields():
	review = {"read_only": 1, "no_copy": 1}
	return {
		"Item": [
			{"fieldname": "rx_section", "fieldtype": "Section Break", "label": "Online Pharmacy", "insert_after": "description"},
			{"fieldname": "rx_show_in_app", "fieldtype": "Check", "label": "Show in App", "insert_after": "rx_section"},
			{
				"fieldname": "rx_composition",
				"fieldtype": "Link",
				"options": "Rx Composition",
				"label": "Composition",
				"insert_after": "rx_show_in_app",
				"search_index": 1,
				"description": "Items that share a composition are offered as substitutes for each other",
			},
			{
				"fieldname": "rx_schedule",
				"fieldtype": "Select",
				"options": SCHEDULES,
				"default": "H",
				"label": "Drug Schedule",
				"insert_after": "rx_composition",
				"description": "G, H and H1 need a prescription in the app. X is never sold in the app.",
			},
			{"fieldname": "rx_column", "fieldtype": "Column Break", "insert_after": "rx_schedule"},
			{"fieldname": "rx_manufacturer", "fieldtype": "Data", "label": "Marketed By", "insert_after": "rx_column"},
			{"fieldname": "rx_pack_label", "fieldtype": "Data", "label": "Pack", "insert_after": "rx_manufacturer", "description": "For example, strip of 10 tablets"},
			{"fieldname": "rx_units_per_pack", "fieldtype": "Float", "label": "Units per Pack", "default": "1", "insert_after": "rx_pack_label", "description": "Tablets, ml or grams. Used to compare prices."},
			{"fieldname": "rx_mrp", "fieldtype": "Currency", "label": "MRP per Pack", "insert_after": "rx_units_per_pack"},
		],
		"Item Group": [
			{"fieldname": "rx_show_in_app", "fieldtype": "Check", "label": "Show in App", "insert_after": "is_group"}
		],
		"Customer": [
			{"fieldname": "rx_mobile", "fieldtype": "Data", "label": "App Mobile Number", "unique": 1, "read_only": 1, "no_copy": 1, "insert_after": "customer_group"},
			{"fieldname": "rx_user", "fieldtype": "Link", "options": "User", "label": "App User", "unique": 1, "read_only": 1, "no_copy": 1, "insert_after": "rx_mobile"},
			{"fieldname": "rx_deletion_requested_on", "fieldtype": "Datetime", "label": "App Account Deleted On", "read_only": 1, "no_copy": 1, "insert_after": "rx_user"},
			{"fieldname": "rx_referral_code", "fieldtype": "Data", "label": "Referral Code", "unique": 1, "read_only": 1, "no_copy": 1, "insert_after": "rx_deletion_requested_on"},
			{"fieldname": "rx_referred_by", "fieldtype": "Link", "options": "Customer", "label": "Referred By", "read_only": 1, "no_copy": 1, "insert_after": "rx_referral_code"},
		],
		"Sales Order": [
			{"fieldname": "rx_section", "fieldtype": "Section Break", "label": "App Order", "insert_after": "items_section", "depends_on": "rx_app_order"},
			{"fieldname": "rx_app_order", "fieldtype": "Check", "label": "Placed in App", "in_standard_filter": 1, "insert_after": "rx_section", **review},
			{"fieldname": "rx_patient_name", "fieldtype": "Data", "label": "Patient", "insert_after": "rx_app_order", **review},
			{"fieldname": "rx_prescription", "fieldtype": "Link", "options": "Rx Prescription", "label": "Prescription", "insert_after": "rx_patient_name", **review},
			{"fieldname": "rx_payment_method", "fieldtype": "Data", "label": "Payment Method", "insert_after": "rx_prescription", **review},
			{"fieldname": "rx_request_id", "fieldtype": "Data", "label": "App Request ID", "unique": 1, "hidden": 1, "insert_after": "rx_payment_method", **review},
			{"fieldname": "rx_column", "fieldtype": "Column Break", "insert_after": "rx_request_id"},
			{
				"fieldname": "rx_review_status",
				"fieldtype": "Select",
				"options": "\nNot Required\nPending\nApproved\nRejected\nCancelled",
				"label": "Prescription Review",
				"in_standard_filter": 1,
				"in_list_view": 1,
				"insert_after": "rx_column",
				**review,
			},
			{"fieldname": "rx_reviewed_by", "fieldtype": "Link", "options": "User", "label": "Reviewed By", "insert_after": "rx_review_status", **review},
			{"fieldname": "rx_reviewed_on", "fieldtype": "Datetime", "label": "Reviewed On", "insert_after": "rx_reviewed_by", **review},
			{"fieldname": "rx_rejection_reason", "fieldtype": "Small Text", "label": "Rejection Reason", "insert_after": "rx_reviewed_on", **review},
			{"fieldname": "rx_delivered_on", "fieldtype": "Datetime", "label": "Delivered to Customer On", "allow_on_submit": 1, "insert_after": "rx_rejection_reason", **review},
			{"fieldname": "rx_payment_section", "fieldtype": "Section Break", "label": "App Payment", "insert_after": "rx_delivered_on", "depends_on": "rx_app_order"},
			{"fieldname": "rx_payment_status", "fieldtype": "Select", "options": "\nAwaiting\nPaid\nRefunded", "label": "Online Payment", "in_standard_filter": 1, "allow_on_submit": 1, "insert_after": "rx_payment_section", **review},
			{"fieldname": "rx_gateway_order", "fieldtype": "Data", "label": "Gateway Order ID", "search_index": 1, "insert_after": "rx_payment_status", **review},
			{"fieldname": "rx_payment_id", "fieldtype": "Data", "label": "Gateway Payment ID", "insert_after": "rx_gateway_order", **review},
			{"fieldname": "rx_payment_column", "fieldtype": "Column Break", "insert_after": "rx_payment_id"},
			{"fieldname": "rx_coupon", "fieldtype": "Link", "options": "Rx Coupon", "label": "Coupon", "insert_after": "rx_payment_column", **review},
			{"fieldname": "rx_coupon_discount", "fieldtype": "Currency", "label": "Coupon Discount", "insert_after": "rx_coupon", **review},
			{"fieldname": "rx_wallet_used", "fieldtype": "Currency", "label": "Wallet Credit Used", "insert_after": "rx_coupon_discount", **review},
		],
	}
