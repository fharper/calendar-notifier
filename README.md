# Calendar Notifier

A menu bar app that shows a macOS notification for each reminder set on your Google Calendar™ events, at the time Google would show it. It only reads your calendars: it has no code that changes anything on Google, and a snooze stays on the Mac.

## Heads-up

I didn't write this code, and I haven't reviewed it. It was written entirely by an AI coding agent, to solve one very specific problem in my own setup. It works for me, but that's the only guarantee I can give, so read it before you run it.

I'm sharing it because it might be useful to someone else, and putting useful things online is still something I care about.

Since it's built around my own needs, I may not merge pull requests, especially ones that take it in a different direction. Suggestions and issues are still welcome: if something is broken or there's a better way to do it, I'd like to know. And if you need it to work differently, fork it and make it yours.

## What it does

- Signs in to one or more Google accounts. Google's CalDAV needs full calendar access even to read, so the sign-in asks for it; the app only reads.
- Lists each account's calendars in the menu, so you pick which ones get notifications. The account's main calendar starts on.
- Every 5 minutes, after the Mac wakes and when the time zone changes, it loads the next 4 weeks and schedules a notification for every popup reminder: the event's own, or the calendar's default when the event uses it. All-day reminders set "on the day", and the calendar's all-day default, come from CalDAV, because Google's Calendar API leaves them out. If CalDAV fails, the other reminders are still scheduled.
- Each notification has Snooze 5, 10 and 15 min buttons. Clicking it opens the event in Google Calendar.
- If syncing fails for an hour, or an account gets signed out, it tells you with a notification. Notifications already scheduled keep showing up in the meantime.
- Opens at login. The menu has an Open at Login switch.
- Settings… in the menu picks the notification sound: a default one, and optionally a different one for each calendar that gets notifications. The lists have the macOS default sound, None, the macOS sounds, and sound files you add, each with a Play button. Play on macOS default plays the sound macOS currently uses for notifications. None has no Play button. Sync problem notifications keep the macOS default sound.
- Add Sound File… in Settings takes an AIFF, WAV or CAF under 30 seconds, in a format macOS plays in notifications (Linear PCM, IMA4, µ-law or A-law). The app keeps a copy in its own folder, and your file stays where it is. Adding a file with the same name again replaces the copy.

## What it doesn't do

- Email reminders are left to Google.
- Declined events, cancelled events and working location entries get no notification.
- A negative reminder on a timed event (a leftover from an Apple Calendar snooze, like -57 minutes) is skipped. On an all-day event, a negative value is Google's "on the day at 6PM" and is used.
- macOS keeps at most 64 pending notifications per app, so it schedules the 60 soonest and adds the next ones as those go by.

## Privacy

Calendar Notifier talks only to Google, has no server of its own, and keeps your sign-ins and choices on your Mac. The [privacy policy](PRIVACY.md) says what it reads, what it keeps and where it goes.
