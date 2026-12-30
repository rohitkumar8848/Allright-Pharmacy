import frappe
from frappe import _
from frappe.model.document import Document


class RxRefund(Document):
	def validate(self):
		before = self.get_doc_before_save()
		if before and before.status == "Done" and self.status != "Done":
			frappe.throw(_("This refund was already paid."))
		if self.method == "Gateway" and self.status == "Done" and not self.gateway_refund_id:
			frappe.throw(_("The payment gateway completes this refund by itself."))

	def on_update(self):
		if self.status == "Done" and self.has_value_changed("status"):
			from rx_store.payments import on_refund_done

			on_refund_done(self)
