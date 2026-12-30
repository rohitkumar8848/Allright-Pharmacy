"""Coupons and promotional wallet credit.

Both lower the price of an order, so ERPNext records them as a discount. Credit is never real money:
refunds go back to the way the customer paid, not to the wallet.
"""

import secrets

import frappe
from frappe import _
from frappe.utils import flt, getdate

LIVE_ORDER = "rx_app_order = 1 AND docstatus < 2 AND IFNULL(rx_review_status, '') NOT IN ('Rejected', 'Cancelled')"


def count_orders(customer: str, coupon: str | None = None) -> int:
	return frappe.db.sql(
		f"SELECT COUNT(*) FROM `tabSales Order` WHERE customer = %s AND {LIVE_ORDER}"
		+ (" AND rx_coupon = %s" if coupon else ""),
		(customer, coupon) if coupon else (customer,),
	)[0][0]


def coupon_discount(code: str, subtotal: float, customer: str | None, lock=False) -> tuple[float, str]:
	"""The discount, or 0 and the reason why the coupon does not apply."""
	c = frappe.db.get_value("Rx Coupon", {"code": code}, "*", as_dict=True, for_update=lock)
	today = getdate()
	if (
		not c
		or not c.enabled
		or (c.valid_from and getdate(c.valid_from) > today)
		or (c.valid_upto and getdate(c.valid_upto) < today)
	):
		return 0, _("This coupon is not valid.")
	if subtotal < flt(c.minimum_order):
		return 0, _("Add ₹{0} more to use this coupon.").format(f"{flt(c.minimum_order) - subtotal:g}")
	if customer:
		if c.first_order_only and count_orders(customer):
			return 0, _("This coupon is for your first order only.")
		if c.uses_per_customer and count_orders(customer, c.name) >= c.uses_per_customer:
			return 0, _("You have already used this coupon.")
	if c.total_uses:
		used = frappe.db.sql(f"SELECT COUNT(*) FROM `tabSales Order` WHERE rx_coupon = %s AND {LIVE_ORDER}", c.name)
		if used[0][0] >= c.total_uses:
			return 0, _("This coupon has been used up.")
	off = flt(c.discount) if c.discount_type == "Amount" else subtotal * flt(c.discount) / 100
	if c.discount_type == "Percent" and flt(c.max_discount):
		off = min(off, flt(c.max_discount))
	# Always leave one rupee to pay. ERPNext and payment gateways do not take an order of zero.
	return flt(max(min(off, subtotal - 1), 0), 2), ""


def balance(customer: str) -> float:
	return flt(frappe.db.sql("SELECT SUM(amount) FROM `tabRx Wallet Entry` WHERE customer = %s", customer)[0][0], 2)


def usable_credit(customer: str, amount: float) -> float:
	most = flt(frappe.get_cached_doc("Rx Store Settings").wallet_max_percent) or 0
	return flt(max(min(balance(customer), amount * most / 100, amount - 1), 0), 2)


def add_entry(customer: str, amount: float, kind: str, unique_key: str, **values):
	"""The unique key makes every automatic entry happen at most once."""
	if not amount or frappe.db.exists("Rx Wallet Entry", {"unique_key": unique_key}):
		return
	frappe.get_doc(
		{"doctype": "Rx Wallet Entry", "customer": customer, "amount": amount, "kind": kind, "unique_key": unique_key, **values}
	).insert(ignore_permissions=True)


def return_credit(so):
	"""Gives back the credit of an order that did not go ahead."""
	if flt(so.rx_wallet_used):
		add_entry(so.customer, flt(so.rx_wallet_used), "Returned from Order", f"back:{so.name}", sales_order=so.name)


def referral_code(customer: str) -> str:
	code = frappe.db.get_value("Customer", customer, "rx_referral_code")
	if not code:
		# No letters or digits that look alike
		code = "".join(secrets.choice("ABCDEFGHJKMNPQRSTUVWXYZ23456789") for _i in range(8))
		frappe.db.set_value("Customer", customer, "rx_referral_code", code)
	return code


def apply_referral(customer: str, code: str):
	frappe.db.get_value("Customer", customer, "name", for_update=True)
	if frappe.db.get_value("Customer", customer, "rx_referred_by"):
		frappe.throw(_("You have already used a referral code."))
	if count_orders(customer):
		frappe.throw(_("Referral codes are for new customers, before their first order."))
	friend = frappe.db.get_value("Customer", {"rx_referral_code": (code or "").strip().upper() or "-"})
	if not friend or friend == customer:
		frappe.throw(_("That referral code is not valid."))
	frappe.db.set_value("Customer", customer, "rx_referred_by", friend)
	amount = flt(frappe.get_cached_doc("Rx Store Settings").referral_welcome)
	add_entry(customer, amount, "Referral Welcome", f"welcome:{customer}", friend=friend)


def reward_referrer(so):
	friend = frappe.db.get_value("Customer", so.customer, "rx_referred_by")
	amount = flt(frappe.get_cached_doc("Rx Store Settings").referral_reward)
	if not friend or not amount:
		return
	key = f"reward:{so.customer}"
	if frappe.db.exists("Rx Wallet Entry", {"unique_key": key}):
		return
	add_entry(friend, amount, "Referral Reward", key, friend=so.customer)
	from rx_store.notify import notify

	notify(friend, _("You earned ₹{0}").format(f"{amount:g}"), _("Your friend's first order was delivered."))
