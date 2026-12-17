# FCP Time Tracker

A Mac menu bar app that tracks how long you spend in Final Cut Pro, split by
library, event and project, with reports for billable hours per client.

## Install

Needs macOS 13 or later and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./build-app.sh
```

This builds `FCP Time Tracker.app`, installs it in `~/Applications` and opens it.
A clock appears in the menu bar. Turn on **Launch at login** in Reports › Settings.

## How tracking works

- Time counts only while Final Cut Pro is the frontmost app and you've used the
  keyboard or mouse within the idle limit (5 minutes by default, adjustable).
  When you go idle, the idle stretch isn't counted.
- The app finds the libraries Final Cut has open, then watches the
  `CurrentVersion.fcpevent` databases inside them. Every event and every project
  has one, and Final Cut saves to it as you edit. Whatever saved most recently is
  what you're working on. During playback nothing saves, so the last project is kept.
- Work in an event without a project (organizing, keywording, logging clips) is
  logged as "Event work (no project)" under that event.
- Nothing is sent anywhere. Data lives in
  `~/Library/Application Support/FCPTimeTracker/tracker.sqlite`.

## Clients and billing

Each event bills to a client. By default the client is the event's name; in
**Reports › Clients & Rates** you can assign events to a client (several events
can share one) and set an hourly rate per client.

**Reports › Summary** shows hours and billable amounts by client › event ›
project for today, this or last week, this or last month, this year or a custom
range, with a chart and CSV export. **Sessions** lists every tracked stretch,
lets you delete time you don't want to bill, and add time by hand.

## Troubleshooting

Reports › Settings › "What it sees in Final Cut" shows the libraries found and
the most recently saved events and projects. If a library on an external drive
doesn't show up, allow the app to access removable volumes when macOS asks.

## Look and appearance

The app uses a soft UI look: panels are raised out of, or pressed into, one
surface, which is white in light mode and charcoal in dark mode. The accent is
blue, and events use a "colour blocks" palette of red, blue, pink, yellow, green
and orange. Choose **System**, **Light** or **Dark** at the bottom of the Reports
sidebar or in **Reports › Settings**; System follows your Mac's setting.

Text is set in DM Sans and numbers in Outfit, both under the SIL Open Font
License (see `Resources/Fonts`). `build-app.sh` copies them into the app; when
they're missing (for example with `swift run`), the system font is used.

The icon is a clapperboard clock (`Resources/Icon`). `build-app.sh` turns the
light version into `AppIcon.icns` for Finder; while the app runs, its own windows
switch between the light and dark versions to match the appearance. The menu bar
shows the same clapper as a template glyph that macOS tints.
