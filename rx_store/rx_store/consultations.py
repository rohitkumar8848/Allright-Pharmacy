"""Free video consultations with the pharmacy's own registered doctors.

India's Telemedicine Practice Guidelines ask for video before a first prescription of most medicines,
the patient's age and consent, a provisional diagnosis, generic names and the doctor's registration number.
"""

import secrets
from datetime import datetime, timedelta

import frappe
from frappe import _
from frappe.utils import add_days, get_datetime, get_time, getdate, now_datetime

from rx_store.notify import notify

DAYS_AHEAD = 7
NOTICE = timedelta(minutes=15)


def slots(doctor: str) -> list[datetime]:
	d = frappe.get_cached_doc("Rx Doctor", doctor)
	if not d.enabled:
		return []
	taken = {
		get_datetime(t)
		for t in frappe.get_all(
			"Rx Consultation",
			{"doctor": doctor, "status": ("in", ("Booked", "Completed")), "starts_on": (">=", getdate())},
			pluck="starts_on",
		)
	}
	step, earliest, out = timedelta(minutes=max(d.slot_minutes or 15, 5)), now_datetime() + NOTICE, set()
	for n in range(DAYS_AHEAD):
		day = getdate(add_days(getdate(), n))
		for a in d.availability:
			if a.day != day.strftime("%A"):
				continue
			t, end = datetime.combine(day, get_time(a.from_time)), datetime.combine(day, get_time(a.to_time))
			while t + step <= end:
				if t >= earliest and t not in taken:
					out.add(t)
				t += step
	return sorted(out)


def book(customer: str, doctor: str, starts_on: str, patient_name: str, age: int, gender: str, symptoms: str, consent):
	if not consent:
		frappe.throw(_("Agree to the video consultation to continue."))
	if not 0 < int(age) < 120:
		frappe.throw(_("Enter the patient's age."))
	if not patient_name.strip() or not symptoms.strip():
		frappe.throw(_("Fill in the patient's name and what the problem is."))
	# One booking at a time per doctor, so two patients cannot take the same slot.
	if not frappe.db.get_value("Rx Doctor", doctor, "name", for_update=True):
		frappe.throw(_("This doctor is not available."))
	if frappe.db.count("Rx Consultation", {"customer": customer, "status": "Booked"}) >= 3:
		frappe.throw(_("You already have 3 consultations booked."))
	when = get_datetime(starts_on)
	if when not in slots(doctor):
		frappe.throw(_("That time was just taken. Choose another."))
	server = (frappe.get_cached_doc("Rx Store Settings").video_server or "").rstrip("/")
	doc = frappe.get_doc(
		{
			"doctype": "Rx Consultation",
			"customer": customer,
			"doctor": doctor,
			"starts_on": when,
			"patient_name": patient_name.strip()[:140],
			"age": int(age),
			"gender": gender,
			"symptoms": symptoms.strip()[:2000],
			"consent_on": now_datetime(),
			"video_url": f"{server}/rx-{secrets.token_urlsafe(18)}" if server else None,
		}
	).insert(ignore_permissions=True)
	notify(customer, _("Consultation booked"), when.strftime("%d %b, %I:%M %p"), "consultation", doc.name)
	return doc


def own_doctor(user: str | None = None) -> str | None:
	return frappe.db.get_value("Rx Doctor", {"user": user or frappe.session.user})


def query_conditions(user: str | None = None) -> str:
	user = user or frappe.session.user
	if "System Manager" in frappe.get_roles(user):
		return ""
	return f"`tabRx Consultation`.doctor = {frappe.db.escape(own_doctor(user) or '-')}"


def has_permission(doc, ptype=None, user=None) -> bool:
	user = user or frappe.session.user
	return "System Manager" in frappe.get_roles(user) or doc.doctor == own_doctor(user)


def _booked(name: str):
	doc = frappe.get_doc("Rx Consultation", name, for_update=True)
	doc.check_permission("write")
	if doc.doctor != own_doctor():
		frappe.throw(_("Only the doctor of this consultation can do this."), frappe.PermissionError)
	if doc.status != "Booked":
		frappe.throw(_("This consultation is already {0}.").format(doc.status))
	return doc


@frappe.whitelist(methods=["POST"])
def complete(name: str):
	doc = _booked(name)
	doc.status = "Completed"
	if doc.medicines:
		if not (doc.diagnosis or "").strip():
			frappe.throw(_("Write a provisional diagnosis before you prescribe."))
		comps = [m.composition for m in doc.medicines]
		if frappe.db.exists("Item", {"rx_composition": ("in", comps), "rx_schedule": "X"}):
			frappe.throw(_("Schedule X medicines cannot be prescribed in a video consultation."))
		doctor = frappe.get_doc("Rx Doctor", doc.doctor)
		doc.prescription = (
			frappe.get_doc(
				{
					"doctype": "Rx Prescription",
					"customer": doc.customer,
					"patient_name": doc.patient_name,
					"consultation": doc.name,
					"doctor_name": doctor.doctor_name,
					"doctor_registration_no": doctor.registration_no,
					"prescription_date": getdate(),
				}
			)
			.insert(ignore_permissions=True)
			.name
		)
	doc.save()
	notify(
		doc.customer,
		_("Your prescription is ready") if doc.prescription else _("Consultation completed"),
		_("Open the consultation for the doctor's advice."),
		"consultation",
		doc.name,
	)


@frappe.whitelist(methods=["POST"])
def no_show(name: str):
	doc = _booked(name)
	doc.status = "No show"
	doc.save()


def medicines(consultation: str | None) -> list[dict]:
	if not consultation:
		return []
	return [
		{"medicine": frappe.db.get_value("Rx Composition", m.composition, "composition"), "dosage": m.dosage, "days": m.days, "note": m.note or ""}
		for m in frappe.get_doc("Rx Consultation", consultation).medicines
	]


@frappe.whitelist()
def prescribed(prescription: str) -> dict:
	"""For the pharmacist, who cannot open the consultation itself."""
	rx = frappe.get_doc("Rx Prescription", prescription)
	rx.check_permission("read")
	diagnosis = rx.consultation and frappe.db.get_value("Rx Consultation", rx.consultation, "diagnosis")
	return {"medicines": medicines(rx.consultation), "diagnosis": diagnosis or ""}
