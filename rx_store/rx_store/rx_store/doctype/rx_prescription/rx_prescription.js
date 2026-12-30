frappe.ui.form.on("Rx Prescription", {
	async refresh(frm) {
		const pages = rx_store.prescription_pages(frm.doc);
		frm.get_field("preview").$wrapper.html(pages + (await rx_store.prescribed(frm.doc)));
	},
});
