import frappe
from frappe import _
from frappe.model.document import Document


class RxPrescription(Document):
	def validate(self):
		if not self.files and not self.consultation:
			frappe.throw(_("Add at least one page."))
