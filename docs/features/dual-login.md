# Dual login: two accounts in one browser

Some people have two accounts on the forum for good reason, a personal one and one for a business, say. Dual login lets them stay signed in to both in one browser and switch between them from the user menu, without logging out and in. An admin decides which two accounts belong together.

## How it works

- **An admin pairs two accounts.** Admin → Plugins → Jtech Tools → **Dual login**: pick the two accounts and press **Pair accounts**. Each account can be in only one pair.
- **The member adds the other account.** Signed in as one of them, they open Preferences → Account → **Second account**, press **Add @name** and sign in to the other account with its own password, and its two-factor code or security key if it has one. This is the forum's normal login, with the same limits on attempts.
- **Then they switch.** A button at the bottom of the user menu switches to the other account. The page reloads as that account. Other open tabs reload too.
- **Log out of @name** in the same place signs the browser out of the account it isn't using.

Only that browser is signed in to both. Another browser or phone signed in to one of the accounts isn't affected.

## What ends it

Switching stops at once, with nothing to clean up first, when:

- an admin unpairs the accounts;
- either account is suspended, silenced, deactivated, made staff, anonymized or deleted;
- either account changes its password or logs out of all devices;
- the browser logs out (this signs it out of both);
- the other account's session runs out, the same as any login left unused for core's `maximum_session_age` (60 days by default). Each switch starts that account's session fresh, so this only happens to an account nobody switched to for that long;
- local logins are turned off, or DiscourseConnect is turned on;
- Dual login or Jtech Tools is switched off.

A cleanup runs every 15 minutes so the unused sessions also leave the accounts' device lists.

**Unpairing ends dual login, not the accounts' other sessions.** The account the browser is using stays signed in. Anything made from a switched-in session (a user API key for an app, a Dumbcourse sign-in on another device) is an ordinary session of that account and stays. To sign an account out everywhere, use **Log out** on its admin page.

## Who can't be paired

Staff (admins and moderators), bots and the system account, staged, inactive, unconfirmed or unapproved accounts, suspended and silenced accounts, anonymous-mode accounts and anonymized accounts. There's no setting to allow any of these: a staff account in a pair would let a member's browser become a staff session without the staff login checks.

## Security

- Adding the second account always takes that account's own login: password, then two-factor or a security key if it has them. It uses the same per-address limits as the login page, plus 10 attempts an hour per member. The account added is always the paired one, whatever the browser sends.
- The browser keeps one session cookie, as usual. The account it isn't using is held on the server as a session of its own that nothing can sign in with. Every switch issues new sessions for both accounts and throws the old ones away, so an old copy of the cookie stops working.
- Switching only works in the browser that added the account, never with API keys, app keys or an admin impersonating someone.
- A switched-in session never counts as a fresh login, so changing the account's password, email or two-factor still asks for that account's password.
- Every pairing, unpairing, sign-in, failed attempt, switch and log-out is in the staff action log (Admin → Logs → Staff actions), which only admins see.
- Nobody else can see that two accounts are paired: not other members, not moderators, not apps. Admins see it in the tab and on each account's admin page. Core's own IP tools may already hint that two accounts share a network.

## What it doesn't stop

One person holds two accounts, as they could always by logging out and in. Pairing makes that known to admins.

- **Mod elections** count a pair as one person: one ballot and one candidacy between the two accounts, and neither can rank the other. Two accounts that both hold a ballot, or both run, in an unfinished election can't be paired until an admin sets one aside.
- Polls, likes, flags, reactions, dislikes and ad votes aren't limited. Pair accounts knowing that.
- Suspending or silencing one account of a pair doesn't restrict the other. Restrict both if the person should be kept out.

## Good to know

- After a switch, this browser's push notifications go to the account in use.
- Each switch adds two "generate" rows to core's session log, which core keeps.
- Dumbcourse shares the browser's session, so it shows whichever account is in use. An open Dumbcourse tab isn't told about a switch, and Dumbcourse push devices get both accounts' notifications.
- Forums that sign in through DiscourseConnect can't use dual login.

## Settings

Admin → Plugins → Jtech Tools → **Dual login**. The full text of each setting is shown next to it in the admin.

| Setting | Default | What it does |
| --- | --- | --- |
| `dual_login_enabled` | `false` | Lets paired accounts stay signed in to both in one browser and switch between them. |

[← All features](../README.md#features)
