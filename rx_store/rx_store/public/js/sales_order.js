frappe.ui.form.on("Sales Order", {
	refresh(frm) {
		if (!frm.doc.rx_app_order) return;

		if (frm.doc.rx_payment_status === "Awaiting" && frm.doc.docstatus === 0) {
			frm.dashboard.set_headline(__("Waiting for the customer to pay online."), "orange");
			return;
		}

		if (frm.doc.rx_review_status === "Pending" && frm.doc.docstatus === 0) {
			frm.dashboard.set_headline(__("Waiting for a pharmacist to review the prescription."), "orange");
			if (frm.doc.rx_prescription) {
				frm.add_custom_button(__("View Prescription"), () =>
					frappe.set_route("Form", "Rx Prescription", frm.doc.rx_prescription)
				);
			}
			if (frappe.user.has_role("Rx Pharmacist")) {
				frm.add_custom_button(__("Approve"), () => approve(frm), __("Prescription"));
				frm.add_custom_button(__("Reject"), () => reject(frm), __("Prescription"));
			}
		}

		if (frm.doc.docstatus === 1 && frm.doc.per_delivered >= 100 && !frm.doc.rx_delivered_on) {
			frm.add_custom_button(__("Mark as Delivered"), () => call(frm, "mark_delivered", {}));
		}
		if (frm.doc.docstatus === 1 && !frm.doc.rx_delivered_on) {
			frm.add_custom_button(__("Add Tracking Number"), () =>
				frappe.prompt(
					[
						{ fieldname: "courier", fieldtype: "Data", label: __("Courier"), reqd: 1 },
						{ fieldname: "awb", fieldtype: "Data", label: __("Tracking Number (AWB)"), reqd: 1 },
						{ fieldname: "tracking_url", fieldtype: "Data", options: "URL", label: __("Tracking Link") },
					],
					(v) =>
						frappe
							.call({ method: "rx_store.orders.add_tracking", args: { sales_order: frm.doc.name, ...v } })
							.then(() => frappe.show_alert(__("The customer can now track this order."))),
					__("Add Tracking Number")
				)
			);
		}
	},
});

function call(frm, method, args) {
	return frappe
		.call({ method: `rx_store.review.${method}`, args: { sales_order: frm.doc.name, ...args }, freeze: true })
		.then(() => frm.reload_doc());
}

async function approve(frm) {
	const rx = await frappe.db.get_doc("Rx Prescription", frm.doc.rx_prescription);
	frappe.prompt(
		[
			{ fieldname: "ordered", fieldtype: "HTML", options: await ordered_items(frm) },
			{ fieldname: "pages", fieldtype: "HTML", options: rx_store.prescription_pages(rx) + (await rx_store.prescribed(rx)) },
			{ fieldname: "doctor_name", fieldtype: "Data", label: __("Doctor Name"), reqd: 1, default: rx.doctor_name },
			{ fieldname: "doctor_registration_no", fieldtype: "Data", label: __("Doctor Registration No"), default: rx.doctor_registration_no },
			{ fieldname: "prescription_date", fieldtype: "Date", label: __("Prescription Date"), reqd: 1, default: rx.prescription_date },
			{
				fieldname: "valid_till",
				fieldtype: "Date",
				label: __("Valid Till"),
				description: __("Leave empty for 6 months from the prescription date"),
			},
		],
		(values) => call(frm, "approve", values),
		__("Approve and confirm the order"),
		__("Approve")
	);
}

function reject(frm) {
	frappe.prompt(
		[{ fieldname: "reason", fieldtype: "Small Text", label: __("Reason shown to the customer"), reqd: 1 }],
		(values) => call(frm, "reject", values),
		__("Reject prescription"),
		__("Reject")
	);
}

// The order may hold a substitute brand, so show the salt to compare with the prescription.
async function ordered_items(frm) {
	const items = await frappe.db.get_list("Item", {
		filters: { name: ["in", frm.doc.items.map((d) => d.item_code)] },
		fields: ["name", "rx_schedule", "rx_pack_label", "rx_composition.composition as salt"],
		limit: 0,
	});
	const by_code = Object.fromEntries(items.map((i) => [i.name, i]));
	const esc = (v) => frappe.utils.escape_html(String(v || ""));
	const rows = frm.doc.items.map((d) => {
		const i = by_code[d.item_code] || {};
		return `<li><b>${esc(d.qty)} × ${esc(d.item_name)}</b>, ${esc(i.salt)}, ${esc(i.rx_pack_label)} (${esc(i.rx_schedule)})</li>`;
	});
	return `<p>${__("Ordered for {0}", [esc(frm.doc.rx_patient_name)])}</p><ul>${rows.join("")}</ul>`;
}
