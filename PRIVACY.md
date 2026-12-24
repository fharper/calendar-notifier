# Privacy Policy

Calendar Notifier is a macOS menu bar app that shows a notification for each reminder on your Google Calendar™ events. It runs on your Mac. This policy explains what it reads from your Google account, what it keeps, and where that goes.

## What it reads from Google

- Your Google account's email address, to tell your accounts apart.
- The list of your calendars, so you can pick which ones get notifications.
- The events and reminders of the calendars you pick, for the next 4 weeks.

The sign-in asks for full access to Google Calendar because Google's CalDAV needs it even to read. Calendar Notifier only reads: it has no code that creates, changes or deletes anything on Google.

## Where it goes

Calendar Notifier talks only to Google: `accounts.google.com` and `oauth2.googleapis.com` to sign in, `www.googleapis.com` for the Google Calendar API, and `apidata.googleusercontent.com` for CalDAV. There is no Calendar Notifier server. Nothing is sent to the developer or to anyone else, and the app has no analytics, tracking or ads.

## What it keeps on your Mac

- Each account's Google sign-in, in the macOS Keychain.
- Account email addresses, calendar choices and sound choices, in the app's settings.
- Scheduled notifications, each with an event's title, start time and link, until they show or the next sync replaces them.
- Short status lines in the macOS log, such as the email address of an account that signs in, calendar IDs and counts.
- Sound files you add, copied into the app's own folder.

## Removing it

Remove Account… in the app's menu deletes that account's sign-in from the Keychain and its scheduled notifications. To also revoke the app's access on Google's side, go to <https://myaccount.google.com/connections>.

## Google API Services User Data Policy

Calendar Notifier's use of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

## Questions

Open an issue in this repository, or email <hi@fred.dev>.
