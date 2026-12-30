import frappe
from frappe import _
from frappe.rate_limiter import rate_limit

from rx_store import consultations
from rx_store.auth import current_customer
from rx_store.notify import notify


@frappe.whitelist(allow_guest=True, methods=["GET"])
def doctors():
	out = []
	for d in frappe.get_all(
		"Rx Doctor",
		{"enabled": 1},
		["name", "doctor_name", "registration_no", "qualification", "speciality", "languages"],
		order_by="doctor_name",
	):
		out.append({**{k: v or "" for k, v in d.items()}, "slots": [str(s) for s in consultations.slots(d.name)]})
	return out


@frappe.whitelist(methods=["POST"])
@rate_limit(limit=30, seconds=3600)
def book(doctor: str, starts_on: str, patient_name: str, age: int, gender: str, symptoms: str, consent: bool):
	doc = consultations.book(
		current_customer(), doctor, starts_on, patient_name, age, gender, symptoms, consent
	)
	return get(doc.name)


@frappe.whitelist(methods=["GET"])
def mine():
	names = frappe.get_all(
		"Rx Consultation", {"customer": current_customer()}, pluck="name", order_by="starts_on desc", limit=30
	)
	return [get(n) for n in names]


@frappe.whitelist(methods=["GET"])
def get(name: str):
	d = _own(name)
	doctor = frappe.get_cached_doc("Rx Doctor", d.doctor)
	done = d.status == "Completed"
	return {
		"name": d.name,
		"doctor_name": doctor.doctor_name,
		"registration_no": doctor.registration_no,
		"qualification": doctor.qualification,
		"starts_on": str(d.starts_on),
		"status": d.status,
		"patient_name": d.patient_name,
		"symptoms": d.symptoms,
		"video_url": (d.video_url or "") if d.status == "Booked" else "",
		"diagnosis": (d.diagnosis or "") if done else "",
		"advice": (d.advice or "") if done else "",
		"medicines": consultations.medicines(d.name) if done else [],
		"prescription": d.prescription or "",
	}


def _own(name: str):
	if frappe.db.get_value("Rx Consultation", name, "customer") != current_customer():
		frappe.throw(_("Consultation not found."), frappe.DoesNotExistError)
	return frappe.get_doc("Rx Consultation", name)


@frappe.whitelist(methods=["POST"])
def cancel(name: str):
	_own(name)
	d = frappe.get_doc("Rx Consultation", name, for_update=True)
	if d.status != "Booked":
		frappe.throw(_("This consultation can no longer be cancelled."))
	d.status = "Cancelled"
	d.save(ignore_permissions=True)
	notify(d.customer, _("Consultation cancelled"), "", "consultation", name)
	return get(name)
