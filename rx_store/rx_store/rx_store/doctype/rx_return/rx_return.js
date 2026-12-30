frappe.ui.form.on("Rx Return", {
	refresh(frm) {
		const call = (method, args) =>
			frappe
				.call({ method: `rx_store.returns.${method}`, args: { name: frm.doc.name, ...args }, freeze: true })
				.then(() => frm.reload_doc());
		if (frm.is_new()) return;
		if (frm.doc.status === "Requested") {
			for (const [label, approve] of [
				[__("Approve"), 1],
				[__("Reject"), 0],
			]) {
				frm.add_custom_button(label, () =>
					frappe.prompt(
						[{ fieldname: "note", fieldtype: "Small Text", label: __("Note to the customer"), reqd: !approve }],
						(v) => call("decide", { approve, note: v.note }),
						label
					)
				);
			}
		}
		if (frm.doc.status === "Approved") {
			frm.add_custom_button(__("Parcel Received"), () =>
				frappe.confirm(__("Return the stock and start the refund?"), () => call("receive"))
			);
		}
	},
});
