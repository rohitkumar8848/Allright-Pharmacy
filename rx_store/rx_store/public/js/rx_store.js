frappe.provide("rx_store");

// Shows the uploaded pages, so the pharmacist can read them without opening each file.
rx_store.prescription_pages = (doc) =>
	(doc.files || [])
		.map(({ file }) => {
			const url = encodeURI(file || "");
			const safe = frappe.utils.escape_html(url);
			return /\.pdf$/i.test(url)
				? `<p><a href="${safe}" target="_blank" rel="noopener">${__("Open PDF page")}</a></p>`
				: `<p><a href="${safe}" target="_blank" rel="noopener">
					<img src="${safe}" alt="${__("Prescription page")}" style="max-width:100%;max-height:420px"></a></p>`;
		})
		.join("");

// Medicines that the pharmacy's own doctor prescribed in a video consultation.
rx_store.prescribed = async (doc) => {
	if (!doc.consultation) return "";
	const esc = (v) => frappe.utils.escape_html(String(v || ""));
	const { message: m } = await frappe.call("rx_store.consultations.prescribed", { prescription: doc.name });
	const rows = m.medicines.map((x) => `<li><b>${esc(x.medicine)}</b>, ${esc(x.dosage)}, ${esc(x.days)} days. ${esc(x.note)}</li>`);
	return `<p>${__("Prescribed in a video consultation for {0}", [esc(m.diagnosis)])}</p><ul>${rows.join("")}</ul>`;
};
