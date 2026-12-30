# Allright-Pharmacy

A pharmacy app for Android and iOS that runs on Frappe and ERPNext.

- `rx_store/` is the Frappe app. It adds the mobile API, prescription review, payments, coupons, returns and consultations to ERPNext 16.
- `rx_app/` is the Flutter app for Android and iOS.

ERPNext stays the only source of truth: items, prices, batches, customers, orders and deliveries are ordinary ERPNext documents.

## How an order flows

1. The customer places an order, with cash on delivery or by paying online. It becomes a Sales Order. An online order that is not paid within 30 minutes is cancelled.
2. If a medicine is Schedule G, H or H1, the order stays a draft until someone with the **Rx Pharmacist** role opens it and presses Prescription > Approve. Approving submits the order. ERPNext refuses to submit it any other way.
3. Without such a medicine, the order is submitted at once.
4. Staff make a Delivery Note as usual. The app then shows "On its way". On the Sales Order they can add the courier and tracking number.
5. The courier's webhook marks the order delivered, or staff press **Mark as Delivered**.
6. The customer can ask for a return. Staff approve it and mark it received in **Rx Return**, which returns the stock to a separate warehouse and starts the refund.

Schedule X medicines never appear in the app. The **Schedule H1 Register** report lists H1 sales with patient, prescriber and batch.

## Set up the backend

```
git clone https://github.com/rohitkumar8848/Allright-Pharmacy.git ~/Allright-Pharmacy
cd ~/frappe-bench
ln -s ~/Allright-Pharmacy/rx_store apps/rx_store
./env/bin/pip install -e apps/rx_store
printf '\nrx_store\n' >> sites/apps.txt
bench build --app rx_store
bench --site <site> install-app rx_store
bench restart
```

The Frappe app is in a subfolder, so `bench get-app` cannot take this repository directly. The scheduler and the background workers must run, because they send refunds, push messages and reminders.

Then, in ERPNext:

1. Fill in **Rx Store Settings**: company, warehouse, price list, customer group, territory, delivery fee and its account, licence numbers.
2. Turn on batch tracking in Stock Settings, with batches picked by expiry.
3. Add an **Rx Composition** for each exact salt, strength and form. Tick *Do Not Suggest Substitutes* for medicines where brands should not be swapped.
4. On each Item, fill in the *Online Pharmacy* section and tick *Show in App*. Items with no price in the price list stay hidden.
5. Tick *Show in App* on the Item Groups to list on the home screen.
6. Add **Rx Serviceable Pincode** records, or tick *Deliver to all PIN codes*.
7. Set up **SMS Settings** with your SMS provider. Login codes go through it.
8. Give pharmacists the roles Rx Pharmacist and Sales User.

App prices include tax. If you set a taxes template, its rates must be included in the item rate, otherwise the order is refused.

### Turn on the other features

Each of these stays off, or works only inside the app, until you fill it in. All fields are in **Rx Store Settings** unless another place is named.

| Feature | What to do |
| --- | --- |
| Online payment | Set the gateway to Razorpay, then add its key id, key secret, webhook secret and the account that receives the money. In Razorpay, add the webhook `https://<site>/api/method/rx_store.api.webhook.razorpay` for `payment.captured` and `order.paid`. |
| Push notifications | Create a Firebase project and paste its service account JSON. Then build the app with the Firebase values below. Without this, customers still see messages in the app. |
| Courier tracking | Choose a webhook token. In Shiprocket or a similar service, add the webhook `https://<site>/api/method/rx_store.api.webhook.courier` with that token as `x-api-key`. Staff book the parcel themselves and enter the tracking number. |
| Video consultations | Add each registered medical practitioner in **Rx Doctor** with a user who has the Rx Doctor role, and their weekly hours. Set your own Jitsi server as the video server: on the public `meet.jit.si`, the first person to join may have to sign in. Consultations are free. |
| Coupons | Add **Rx Coupon** records. |
| Referrals and wallet | Set the two credit amounts and how much of an order credit can pay. |
| Returns | Set the number of days and a separate returns warehouse. Refunds of cash orders wait in **Rx Refund** for staff to pay by UPI. |

Refill reminders only remind. They never place an order.

### Try it with sample data

On a test site only:

```
bench --site <site> set-config rx_store_test_mode 1 --parse
bench --site <site> execute rx_store.demo.create
bench --site <site> execute rx_store.demo.add_services
```

Test mode shows the login code in the app instead of sending an SMS, and makes online payment pretend. **Never set it on a live site.**

Run the tests with `bench --site <site> run-tests --app rx_store --lightmode`.

## Build the app

```
cd rx_app
flutter pub get
flutter run                                                    # sample data, no server
flutter run --dart-define=API_URL=https://erp.example.com      # your ERPNext
flutter build appbundle --dart-define=API_URL=https://erp.example.com \
  --dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_APP_ID=... \
  --dart-define=FIREBASE_SENDER_ID=... --dart-define=FIREBASE_PROJECT_ID=...
```

Use an https address, because Android and iOS block plain http in release builds.

### See it in a phone's browser

`rx_app/web_preview.sh` builds the app with sample data as a web page in `rx_app/build/web_preview`. Camera, Razorpay and phone notifications only work in the installed app.

### Rebrand

- Name and colours: `lib/config.dart`
- Name under the icon: `android/app/src/main/AndroidManifest.xml` and `ios/Runner/Info.plist`
- Icon: `android/app/src/main/res/mipmap-*` and `ios/Runner/Assets.xcassets`
- App id: `com.allrightpharmacy.app`, in `android/app/build.gradle.kts` and the iOS project. It cannot change after you publish.

## What has been tested, and what has not

The backend and app tests pass, and the whole flow was run in a browser against ERPNext 16 with the pretend payment gateway.

- Razorpay, Firebase and courier calls were tested only against stand-ins. Try each with its test keys before you go live.
- The app was not run on a phone, and the iOS app was never built.
- iOS push also needs an APNs key in Firebase and the Push Notifications capability in Xcode.
- The Android build is signed with a debug key. Set up release signing before you publish.
- Booking parcels through a courier's API, paid consultations and automatic refill orders are not built.
