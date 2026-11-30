# Pocket Folio

Your monthly budget on iPhone: plan the month, track what actually goes out, and get suggestions at the end of each month. A Mac version comes later.

## What the app does

- **Month**: what's left to spend, income, planned and spent, and your surplus buffer. Tick income as it arrives and bills as you pay them, see each spending item against its plan, and mark savings transfers as moved. The **+** button adds a payment.
- **Months start when you choose**: set the start day in Settings (1st–28th). A month is named after the calendar month most of its days fall in, so 25 Nov – 24 Dec is "December".
- **Two or more incomes**, each with the day it usually arrives.
- **Payments to sort**: Apple Pay payments logged by the Shortcuts automation wait on the Month tab until you put them in an item. Switch on "Always put … in …" once and the next payment from that store sorts itself (merchant rules).
- **Plan**: the template each new month is copied from. Fixed expenses (Simple or Tracked), transfers to pockets (Spending or Savings) and separate budgets. Changes apply from the next month, or tap **Use this plan for the current month**. You can also change an item's plan for one month from the item itself.
- **Review**: planned against spent for each part of the budget, then suggestions worked out from your numbers (items that went over, items that keep running over their plan with a button to raise it, leftovers to move to savings, a thin buffer, bills not marked paid, payments still to sort). Close the month when you're done.
- **History**: every month, with a chart of what went out.
- **Subscriptions** (Settings, or the Cyber item): each subscription with its price, how often it's billed and the next renewal. Shows the monthly total against the Cyber plan, an optional reminder at 10:00 the day before each renewal, and a "renewing this week" note in the review.
- **Written monthly review**: on iPhones with Apple Intelligence, the review starts with a short summary written on the phone from the month's numbers. Nothing is sent out.
- **Bank alerts** (off by default): a Shortcuts automation on the bank app's notifications (iOS 27) or its text messages hands the alert to **Log Bank Alert**. Only the amount, store and time are kept. A purchase that also came through Apple Pay is counted once. Settings → Bank alerts has a test box to paste an alert into.
- **Safe to spend**: once you've done a balance check, the Month summary shows what's genuinely free: the bank balance (your last check, moved on by everything tracked since) plus income still to come, minus bills still to pay, savings not yet moved and what's left in your budgets. Untracked spending lowers it automatically. Tap it for the breakdown.
- **Closing a month** carries the real result over: what the month actually left (income received minus everything out, untracked included) goes to next month's buffer or savings; a shortfall comes out of next month's buffer or a budget you pick. The Month and Plan tabs show it.
- **Balance check** (card on the Month tab): type what the bank shows (and what you owe on the credit card). The first time it's your starting point; after that the app adds up income received, bills paid, spending logged and money moved to savings since then, and shows what isn't tracked. Find it in your statement, take it from your budgets (their "left" drops right away), or take it all from the buffer. If untracked money keeps showing up, the review suggests an "Other" budget. Optional Sunday reminder.
- **Statement import**: pick a CSV statement; the app finds the date, description and amount columns, shows what it found, skips payments already in the app and adds the rest to sort.
- **Privacy**: no bank login, no account, no server. Optional Face ID lock, the screen is hidden in the app switcher, and **Export a backup** saves everything as a JSON file.

## Logging Apple Pay payments

Settings → Log Apple Pay payments walks through it: in the Shortcuts app, make an automation on **Wallet / Transaction**, set to **Run Immediately**, with the **Log Payment** action from Pocket Folio, and pass it the Amount, Merchant and Card from the Shortcut Input. It only fires for payments made by tapping your phone or watch in a shop.

## Building

GitHub builds the app: **Actions → iPhone app** runs on every push to `main`.

To send builds to **TestFlight**, add these repository secrets (Settings → Secrets and variables → Actions). They're the same values as the Sketch Folio and Docs Folio repositories:

| Secret | What it is |
| --- | --- |
| `APPLE_TEAM_ID` | Your Apple Developer team ID |
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | App Store Connect issuer ID |
| `ASC_KEY_P8` | The API key file's contents (`-----BEGIN PRIVATE KEY-----…`) |

You also need an app record in App Store Connect with the bundle ID **app.pocketfolio.ios**.

Without the secrets, the build still compiles everything, so mistakes show up straight away.

## Project layout

```
project.yml                         Xcode project description (XcodeGen makes PocketFolio.xcodeproj)
PocketFolio/PocketFolioApp.swift    app entry, tabs, Face ID lock
PocketFolio/Store/Models.swift      plan, months, items, incomes, payments, merchant rules (SwiftData)
PocketFolio/Store/Budget.swift      month periods, new months from the plan, sorting payments, totals
PocketFolio/Store/Suggestions.swift the month-end suggestions
PocketFolio/Views/                  the screens
PocketFolio/Intents/                the Log Payment action for Shortcuts
Packaging/                          app icon
.github/workflows/ios-app.yml       iPhone build and TestFlight upload
```

The data model is ready for iCloud sync (every field has a default and relationships are optional), which comes with the Mac app.
