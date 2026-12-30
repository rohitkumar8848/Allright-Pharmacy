import frappe
from frappe import _
from frappe.rate_limiter import rate_limit
from frappe.utils import getdate

from rx_store.auth import current_customer

MAX_BYTES = 8 * 1024 * 1024
MAX_FILES = 5
# The type comes from the first bytes, not from the name or the header that the phone sends.
SIGNATURES = ((b"\xff\xd8\xff", "jpg"), (b"\x89PNG\r\n\x1a\n", "png"), (b"%PDF-", "pdf"))


@frappe.whitelist(methods=["POST"])
@rate_limit(limit=60, seconds=3600)
def upload(patient_name: str):
	customer = current_customer()
	if not patient_name.strip():
		frappe.throw(_("Enter the patient's name."))
	files = frappe.request.files.getlist("files")
	if not files or len(files) > MAX_FILES:
		frappe.throw(_("Add between 1 and {0} pages.").format(MAX_FILES))
	pages = []
	for f in files:
		content = f.stream.read(MAX_BYTES + 1)
		kind = next((ext for sig, ext in SIGNATURES if content.startswith(sig)), None)
		if not kind:
			frappe.throw(_("Use a JPG, PNG or PDF file."))
		if len(content) > MAX_BYTES:
			frappe.throw(_("Each file must be smaller than 8 MB."))
		if (kind, content) not in pages:  # the same photo picked twice
			pages.append((kind, content))

	name = frappe.model.naming.make_autoname("RX-.YYYY.-.#####", "Rx Prescription")
	doc = frappe.get_doc(
		{"doctype": "Rx Prescription", "customer": customer, "patient_name": patient_name.strip()[:140]}
	)
	for n, (kind, content) in enumerate(pages, 1):
		stored = frappe.get_doc(
			{
				"doctype": "File",
				"file_name": f"{name}-{n}-{frappe.generate_hash(length=8)}.{kind}",
				"attached_to_doctype": "Rx Prescription",
				"attached_to_name": name,
				"is_private": 1,
				"content": content,
			}
		)
		stored.flags.ignore_permissions = True
		stored.insert()
		doc.append("files", {"file": stored.file_url})
	doc.insert(ignore_permissions=True, set_name=name)
	return _as_dict(doc)


def _as_dict(d) -> dict:
	expired = d.valid_till and getdate(d.valid_till) < getdate()
	return {
		"name": d.name,
		"patient_name": d.patient_name,
		"status": "Expired" if expired else d.status,
		"date": str(getdate(d.creation)),
		"valid_till": str(d.valid_till) if d.valid_till else None,
		"reason": d.rejection_reason or "",
		"pages": [f.file.rsplit(".", 1)[-1] for f in d.files],
		"consultation": d.consultation or "",
	}


@frappe.whitelist(methods=["GET"])
def mine():
	names = frappe.get_all(
		"Rx Prescription", {"customer": current_customer()}, pluck="name", order_by="creation desc", limit=50
	)
	return [_as_dict(frappe.get_doc("Rx Prescription", n)) for n in names]


@frappe.whitelist(methods=["GET"])
def page(name: str, number: int = 1):
	"""Streams one page to its owner. Private files are otherwise closed to app customers."""
	customer = current_customer()
	if frappe.db.get_value("Rx Prescription", name, "customer") != customer:
		frappe.throw(_("Prescription not found."), frappe.DoesNotExistError)
	files = frappe.get_doc("Rx Prescription", name).files
	if not 1 <= int(number) <= len(files):
		frappe.throw(_("Page not found."), frappe.DoesNotExistError)
	doc = frappe.get_doc("File", {"file_url": files[int(number) - 1].file, "attached_to_name": name})
	frappe.local.response.filename = doc.file_name
	frappe.local.response.filecontent = doc.get_content(encodings=[])
	frappe.local.response.type = "download"
	frappe.local.response.display_content_as = "inline"
