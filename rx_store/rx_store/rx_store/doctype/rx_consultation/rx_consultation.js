frappe.ui.form.on("Rx Consultation", {
	refresh(frm) {
		if (frm.doc.status !== "Booked") return;
		if (frm.doc.video_url) {
			frm.add_custom_button(__("Join Video Call"), () => window.open(frm.doc.video_url, "_blank", "noopener"));
		}
		const run = (method, message) =>
			frappe.confirm(message, async () => {
				if (frm.is_dirty()) await frm.save();
				await frappe.call({
					method: `rx_store.consultations.${method}`,
					args: { name: frm.doc.name },
					freeze: true,
				});
				frm.reload_doc();
			});
		frm.add_custom_button(__("Finish and Prescribe"), () =>
			run("complete", __("Send your diagnosis, medicines and advice to the patient?"))
		).addClass("btn-primary");
		frm.add_custom_button(__("Patient Did Not Join"), () =>
			run("no_show", __("Mark this patient as a no show?"))
		);
	},
});
