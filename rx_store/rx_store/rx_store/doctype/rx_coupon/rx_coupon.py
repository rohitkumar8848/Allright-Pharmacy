import re

import frappe
from frappe import _
from frappe.model.document import Document
from frappe.utils import flt


class RxCoupon(Document):
	def before_insert(self):
		self.code = (self.code or "").strip().upper()

	def validate(self):
		if not re.fullmatch(r"[A-Z0-9]{3,20}", self.code):
			frappe.throw(_("Use 3 to 20 letters and digits for the code."))
		if flt(self.discount) <= 0 or (self.discount_type == "Percent" and flt(self.discount) > 100):
			frappe.throw(_("Enter a valid discount."))
