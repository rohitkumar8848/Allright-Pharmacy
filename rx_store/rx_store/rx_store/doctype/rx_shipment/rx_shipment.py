from frappe import _, db
from frappe.model.document import Document

from rx_store.notify import notify


class RxShipment(Document):
	def on_update(self):
		if self.is_new() or not self.has_value_changed("status"):
			return
		if self.status == "Delivered":
			from rx_store.orders import deliver

			return deliver(self.sales_order)
		title = {
			"Out for delivery": _("Your order arrives today"),
			"Delivery failed": _("We could not deliver your order"),
		}.get(self.status)
		if title:
			customer = db.get_value("Sales Order", self.sales_order, "customer")
			notify(customer, title, _("Open the order for details."), "order", self.sales_order)
