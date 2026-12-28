# Mobile app (Flutter)

One app for owners, staff and members. After sign-in the backend returns `home`
(`owner | staff | member | select_workspace | admin | no_access`) and the router opens that area.
There is no role selector, and route guards block members from owner and staff areas and staff from
modules they lack permission for. The API enforces the same rules independently.

## Structure

```
lib/
  main.dart, app/app.dart
  core/       config (dart-define), theme (tokens shared with the website), network (Dio + refresh rotation),
              storage (secure tokens, offline read cache), routing (GoRouter guards), widgets, push (FCM)
  features/
    authentication/   splash, login, forgot/reset, change password (forced on temporary passwords), workspace switcher
    owner/            owner shell + dashboard
    staff/            staff shell (clock in/out, leave requests) + staff management (permissions, leave, payroll)
    member/           member shell: home, membership, visits, workout, payments
    members/ memberships/ payments/ attendance/ enquiries/ workouts/ expenses/ reports/ notifications/ profile/
test/          unit + widget tests
```

Every data screen shows loading, empty and error states (including offline and access-restricted), and a
read-only banner appears when the gym's subscription is inactive.

## First-time setup

The repository contains `lib/`, `test/` and `pubspec.yaml`. Generate the platform folders once:

```bash
cd mobile
flutter create . --org com.yourcompany --project-name fitnest --platforms android,ios
flutter pub get
flutter analyze
flutter test
```

## Running

```bash
flutter run --dart-define=API_URL=http://10.0.2.2:8000          # Android emulator -> local API
flutter run --dart-define=API_URL=https://api.yourdomain.com --dart-define=APP_NAME=Fitnest
```

Android release builds must call the API over HTTPS. For local HTTP testing on a device, add a debug-only
network security config.

## Push notifications (awaiting configuration)

1. Create a Firebase project and add the Android and iOS apps.
2. Place `google-services.json` in `android/app/` and `GoogleService-Info.plist` in `ios/Runner/`
   (both are git-ignored), and apply the Google Services Gradle plugin as Firebase instructs.
3. Build with `--dart-define=FCM_ENABLED=true`.
4. On the backend set `FCM_ENABLED=true` and `FCM_SERVICE_ACCOUNT_JSON`.

Until then, notifications are delivered in-app only.

## Fonts

Inter and Space Grotesk load through `google_fonts`. To bundle them for offline first launch, download
the `.ttf` files into `assets/google_fonts/` and list that folder under `flutter: assets:` in `pubspec.yaml`.

## Not yet implemented in the app

- Online payment checkout UI for members (backend order creation and verified webhooks exist; a gateway
  SDK such as `razorpay_flutter` still has to be added once credentials exist).
- CSV export copies to the clipboard; there is no file save or share sheet yet.
- Gym profile/settings editing and logo upload are web/API only (logo upload waits for object storage).
