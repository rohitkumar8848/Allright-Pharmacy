app_name = "rx_store"
app_title = "Rx Store"
app_publisher = "Rx Store"
app_description = "Online pharmacy backend for ERPNext"
app_email = "support@example.com"
app_license = "mit"
required_apps = ["erpnext"]

after_install = "rx_store.install.after_install"
after_migrate = "rx_store.install.after_migrate"

# Signs app customers in from their per-device token. See rx_store/auth.py.
auth_hooks = ["rx_store.auth.authenticate"]

app_include_js = "/assets/rx_store/js/rx_store.js"
doctype_js = {"Sales Order": "public/js/sales_order.js"}

doc_events = {
	"Sales Order": {
		"validate": "rx_store.review.validate_review_fields",
		"before_submit": "rx_store.review.require_approved_prescription",
		"on_submit": "rx_store.orders.on_submit",
		"on_cancel": "rx_store.orders.on_cancel",
		"on_trash": "rx_store.orders.on_trash",
	},
	"Delivery Note": {"on_submit": "rx_store.orders.on_delivery_note"},
}

# Doctors only see their own consultations.
permission_query_conditions = {"Rx Consultation": "rx_store.consultations.query_conditions"}
has_permission = {"Rx Consultation": "rx_store.consultations.has_permission"}

scheduler_events = {
	"cron": {
		"*/10 * * * *": ["rx_store.orders.expire_unpaid", "rx_store.payments.process_refunds", "rx_store.notify.push_pending"]
	},
	"daily": ["rx_store.auth.delete_expired_sessions", "rx_store.notify.send_refill_reminders"],
}
