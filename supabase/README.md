# EcoCycle Supabase Setup

## FYP2 authentication

The app is configured for the new Supabase project
`https://knhzluuoldxpvipzdmdr.supabase.co`. The project URL and public
publishable key are in `lib/src/config/supabase_config.dart`. These values can be
overridden with `--dart-define=SUPABASE_URL=...` and
`--dart-define=SUPABASE_PUBLISHABLE_KEY=...`. Never put a service-role key or
database password in the Flutter app.

1. Open the new Supabase project, then SQL Editor.
2. Run `auth_setup.sql`. This provisions authentication data only, preserves
   existing accounts, and fills missing profiles for accounts created earlier.
   For bookings and bins, run the original `schema.sql` first if necessary,
   then run `auth_setup.sql` last so the stronger profile rules remain applied.
3. In Authentication > Sign In / Providers > Email, enable Email and Confirm email.
4. Set minimum password length to 8, require letters and numbers, and set Email
   OTP expiration to 600 seconds. Align server password requirements with the app.
5. In Authentication > Emails > Templates, replace Confirm sign up with
   `templates/confirm_signup.html` and Reset password with
   `templates/reset_password.html`. Both templates must contain `{{ .Token }}`.
   The app accepts numeric OTPs of 6 to 8 digits to accommodate project settings.
6. Configure custom SMTP under Authentication > Emails. Supply the SMTP host,
   port, username, password, sender address, and sender name directly in the
   dashboard. The built-in mail service only delivers to project team members
   and has restrictive send limits. Verify the sending address/domain with the
   email provider before testing other addresses.
7. Test signup, email verification, login, logout, restart/session restoration,
   password recovery, invalid/expired OTP, resending, and login with the new
   password. Set up rate limits before a public release.

No redirect/deep-link configuration is required for the code-entry flow.
The Reset password template must send a code, not only a recovery link.

## Stored data

| Location | Contents |
| --- | --- |
| `auth.users` (Authentication > Users) | Verified email, identity, salted password hash and server-side sign-in timestamps. Managed by Supabase Auth. |
| `public.profiles` | Name, contact details, customer/collector/admin role, account status, reward points, and last app login time. |
| `public.auth_activity` | Authenticated app activity: login, logout, registration verification and password reset, with server-generated timestamps. |

Passwords, OTPs and session tokens are never inserted into public tables.
`auth_activity` is application telemetry, not an authoritative security audit:
Supabase Auth audit logs are the source for server-verified authentication
events and failed attempts. Activity logging is best effort so an unavailable
logging endpoint does not undo a successful password change or sign-in.
Rows can only be read by their owner or an active admin; client code cannot
insert arbitrary rows or change account roles/reward balances.

## Account roles

Public registration creates customers only. Create/verify staff test accounts,
then assign their role through the trusted Supabase SQL Editor:

```sql
update public.profiles
set role = 'admin'
where email = 'your-admin-email@example.com';

update public.profiles
set role = 'collector'
where email = 'your-collector-email@example.com';
```

## Existing realtime features

Realtime is enabled in `schema.sql` for:

- `public.bookings`
- `public.smart_bins`

The Flutter app currently connects these realtime tables to:

- Customer booking records
- Customer smart bin map and bin list
- Admin smart bin dashboard
- Admin smart bin operations page

## Details required from the project owner

- The new Project URL and publishable key have been supplied and configured.
- The Auth settings endpoint was verified reachable; Email and Confirm email
  were enabled. `public.profiles` was missing, so the SQL setup is still required.
- If the project changed: provide the new Project URL and publishable/anon key.
- Run `auth_setup.sql`, then confirm which tables already exist.
- Configure the two email templates, Confirm email and OTP expiration above.
- Choose an email/SMTP provider and configure the sender credentials in the
  dashboard. No SMTP credentials are required in the mobile app.
- Identify which verified account should become the initial admin or collector.

## SMTP information

Supabase needs the provider's SMTP host, port, username, SMTP password/key,
verified sender email address, and sender name (for example, `EcoCycle`).
Set these values in Authentication > Emails > SMTP Settings in the dashboard.
SMTP passwords and provider API keys belong in the dashboard, not in Flutter
source code. The app only needs the Supabase URL and public publishable key.

The project owner can provide the provider name, intended sender address, and
whether a custom sending domain is available. Enter secret credentials directly
in the dashboard; sharing an ordinary email account password is unnecessary.

After SMTP setup, apply `templates/confirm_signup.html` to Confirm sign up and
`templates/reset_password.html` to Reset password. Test delivery using a
registered test email address after running `auth_setup.sql`.

Official references:
- https://supabase.com/docs/reference/dart/auth-verifyotp
- https://supabase.com/docs/guides/auth/auth-email-templates
- https://supabase.com/docs/guides/auth/auth-smtp
- https://supabase.com/docs/guides/auth/password-security
