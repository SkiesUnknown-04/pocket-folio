# Pocket Folio

Your monthly budget on iPhone: plan the month, track what actually goes out, and get suggestions at the end of each month. A Mac version comes later.

## What the app does

Three looks for the Month screen (Settings → Month screen). **Simple**, the default, shows two numbers, **Left to pay this month** (bills, transfers, pocket money and savings not done yet) and **In my account now** (the balance last typed in, lowered by itself as things are marked paid), then what's left after paying everything, and the list of what's left to pay. A line marks where the account runs out. Savings come last and can take just what's left; a month that falls short isn't carried over. Income shows only while it's being waited for. Pockets and limits, back on track, things to buy, the buffer and the full table are one tap away. **Detailed** shows every number on one screen; **Calm** shows one number and one next step at a time (designed with ADHD in mind). The data is the same either way.

- **Detailed Month**: a dark summary with **Left to spend** (each pocket and the limits), the month as a small statement (income, minus bills and transfers, pockets, limits, savings, equals money with no job yet), sent and paid against the total with what's still to send, and spent so far, buffer, to win back and money saved for things to buy, plus the bank balance from the last check. Cards for anything to do (payday, payments to sort, closing last month, to win back, a want to decide, the money check). Then every section open with its totals: income, bills and transfers (planned, paid, left to pay, and the done list, which can be hidden), pockets (from last month, sent, spent, left, a day's amount and the pace), limits, savings and the buffer with its latest lines, the back-on-track plan (where each month's money comes from and what it covers), things to buy (saved, a month's amount, roughly when it's ready) and where the income goes as one split bar.
- **Must pay and optional**: the Simple screen's big number is **Must pay this month** (bills and transfers), with the optional things (pockets, savings, back-on-track refills, money set aside to buy something) as a smaller line and their own list, **If there's money**. Any optional thing can be **skipped for the month** (it says first what that means: a plan finishing a month later, or renewals still due in Cyber), brought back, or sent something anyway from the split. Nothing skipped is carried into the next month. Each plan item has a **Can skip in a tight month** switch.
- **Split between pockets**: when there isn't enough for every pocket, type what there is, tick the pockets, and it's shared in the same ratio as what each still needs (change one amount and the others adjust). The part not sent stays in Left to pay for this month and isn't carried into the next.
- **Made to scan**: tap a section's header to fold it (its total stays in the header); paid bills fold into one "Done" line. Tap the big number to switch between Left to spend, Still to send and No job yet. The summary shows where the income goes as one split bar, and **where the month ends**: the current account once everything is sent, and the buffer at month end. Each pocket says where it ends at this pace (or the day it runs out) and how its spending compares with last month by today.
- **Every item in one table**: tap the summary for planned, done and left for every item, group totals, the month's totals, and pocket and limit spending against last month by the same day.
- **Five kinds of item**: **Bill** (paid once), **Transfer** (sent and done, not tracked after, like Daily), **Pocket** (its own account: sent on payday, then it goes down as you spend, like Cyber and Outing), **Savings** (moved and left alone) and **Limit** (a cap in your current account, like Health or Judo).
- **Calm Month**: a top box that changes with the month. Before payday it counts down to the next income. When a salary arrives it says how many transfers to make. After that it shows what you can spend today from your daily pocket and the one next thing to do (sort payments, close last month, the Sunday money check). When something unexpected happens it shows how much there is to win back.
- **Payday, one transfer at a time**: the amount, a Copy amount button, then **Done**. Leave halfway and it picks up where you stopped. A salary alert sends a notification with how many transfers are waiting. The payday list shows each income's transfers and whether every dirham has a job.
- **Pockets**: each pocket keeps its balance from month to month. Its bar goes down as you spend, with a mark for where it should be today, and a pace: Steady, Slow down a bit, or Needs a top-up. Update the balance instead of logging every payment, top it up from the buffer, another pocket or the current account, and choose whether payday sends the full amount or tops it up to the limit.
- **Cards**: link a pocket's card by its last 4 digits. Bank alerts that show the card go straight into the pocket; anything else waits in **To sort**, one payment at a time with a suggested home (Yes, Somewhere else, or Later). Or switch on "Sort every card payment myself".
- **Buffer**: a real account with its own balance. Month-end leftovers, back-on-track refills and money set aside for things to buy land here. Shows how many months of bills it covers.
- **Month end in one tap**: each pocket's leftover stays or goes to the buffer, as you usually choose; unplanned money from the current account goes to the buffer or stays. "You kept AED X" first, then **Looks good**.
- **Back on track**: when you take money from the buffer or savings (or need extra from the current account), the app adds it up and builds a plan: 1, 2 or 3 months, what to refill first, and which pockets or limits give a bit each month (it suggests money with no job first, then Outing). Payday then sends less to those pockets and adds the refill transfer by itself.
- **Things to buy**: add something with its price, need or want, and an optional date. Wants wait 7 days first. Save up a monthly amount (set aside on payday, kept in the buffer account) or buy it now from the buffer and win it back. One at a time: needs first, then the earliest date, then the cheapest.
- **Sunday money check**: sort, check each pocket, done. About three minutes.
- **Undo almost everything**: an Undo bar shows for a few seconds after each step, and **Recent changes** (Month ⋯ menu, or Settings) keeps the last 60 days so a step can be undone later: buying, payday transfers, sorting, balance updates, top-ups, plans, closing a month, payments and plan items.
- **History in every account**: the buffer and each pocket (Cyber, Outing…) have their own history: kept from last month, sent on payday, each top-up, payments, balance updates, month-end moves. Tap a line to adjust it (amount, and for top-ups and buffer lines the date and a note), or swipe it to remove it. The balance updates, both sides of a top-up update, and a change in a closed month carries into the months after it (or into the buffer, if that month's leftover went there). Every change can be undone.
- **Concentric corners** (the same idea as Ariakit Tailwind's `ak-frame`): cards, the top box and tinted rows pass their corner radius and padding down, and buttons and icon tiles inside them round to the frame's radius minus the padding, so the curves run parallel. Nested frames adjust to their parent unless forced. See `Views/Frames.swift`.
- **Fill it in for me**: on Add a payment and Add a subscription, paste a bank message or invoice, pick a photo or screenshot, or scan a receipt. The iPhone reads it (Apple Intelligence when the phone has it, simple rules otherwise) and fills in the name, amount and date, and for subscriptions how often it's billed and the next renewal. Filled fields are tinted so you can check them. Nothing is sent anywhere. It knows the bank app's **Transaction details** screen (the big amount, the name under the category, the initiation date, the account debited, and cancelled payments, which fill in as failed) and the iPhone's own subscription page (name, plan, price, "Renews 9 December"), and tidies names like "Www.Milanote.Com" and "Google*Youtubepremium".
- **Months start when you choose**: set the start day in Settings (1st–28th). A month is named after the calendar month most of its days fall in, so 25 Nov – 24 Dec is "December".
- **Plan**: the template each new month is copied from. Tap ⓘ on an item to change its kind, which income pays it, and a pocket's card and refill settings.
- **Review**: planned against what went out, then suggestions worked out from your numbers.
- **History**: every month, with a chart of what went out.
- **Subscriptions tab**: separate from sending money to Cyber, this is about each renewal being paid on time or cancelled. The top shows what Cyber has, what's still due this month and what's left after, with a warning before it runs short. A renewal that's due waits under **Needs you** until it's marked **Paid** (the money comes out of its pocket; below zero is what needs paying back, with **Cover it**), **Skip**, **Failed** or **Cancel it**. A week before, it asks **keep or cancel?**. A bank alert, Apple Pay or statement payment that matches a subscription's name and price ticks it as paid by itself. Each one shows its yearly cost; yearly ones can count a month's share as kept each month; each can be paid from Cyber or another pocket. Reminders three days and one day before. Everything can be undone.
- **Written monthly review** and **Ask Claude about this month**, as before.
- **Bank alerts** (off by default): a Shortcuts automation hands the alert to **Log Bank Alert**. Only the amount, store, time and the card's last 4 digits are kept.
- **Balance check**: type what the bank shows and see what isn't tracked.
- **Statement import**: pick a CSV statement and add what's missing.
- **Privacy**: no bank login, no account, no server. Optional Face ID lock. **Export a backup** saves everything as a JSON file and **Import a backup** brings one back (it replaces what's in the app).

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
