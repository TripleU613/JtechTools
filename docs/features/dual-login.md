# Dual login: linked accounts in one browser

Some people have more than one account on the forum for good reason: a personal one and one for a business, say. Dual login lets them stay signed in to linked accounts in one browser and switch between them from the user menu, without logging out and in. An admin decides which accounts are linked.

## How it works

- **An admin links two accounts.** Admin → Plugins → Jtech Tools → **Dual login**: pick the two accounts and press **Link**. An account can be linked to several others, up to `dual_login_max_accounts` (5 by default).
- **Links don't chain.** Each link joins exactly two accounts. If A is linked to B and to C, that doesn't link B to C.
- **The member adds a linked account.** Signed in as one account, they open Preferences → Account → **Linked accounts**, press **Add @name** next to one of them and sign in to it with its own password, and its two-factor code or security key if it has one. This is the forum's normal login, with the same limits on attempts. Only an account linked directly to the one in use can be added.
- **Then they switch.** The user menu shows a small avatar for each account this browser can switch to. One click switches, and the page reloads as that account. Other open tabs reload too.
- **Switching only crosses a direct link.** From the account in use, the browser can switch to an account that is linked to it and that this browser is already signed in to. Nothing else, even if the browser holds it.
- **Log out of @name** in the same place signs the browser out of that account.

A browser holds at most `dual_login_max_accounts` + 1 accounts at once. Preferences says so when it's full; log out of one to add another.

Only that browser is signed in to the accounts. Another browser or phone signed in to one of them isn't affected.

### An example: one work account, two people

I use a Work account and my own Personal account. A colleague uses the same Work account and his own Personal account. An admin links my Personal to Work, and his Personal to Work.

- In my browser I sign in to my Personal, add Work with its password, and switch between the two.
- My colleague does the same in his browser with his Personal.
- I can't reach his Personal. It isn't linked to mine, so I can't add it from my Personal. After I switch to Work, adding his Personal would need his Personal's own password. My browser never holds his session.
- Elections count my Personal and Work as one person, and his Personal and Work as one person, but my Personal and his are two people.

If one browser holds A, B and C with links A–B and B–C, A can switch to B and B to C, but A can't switch straight to C.

## What ends it

Switching to an account stops at once, with nothing to clean up first, when:

- an admin unlinks it from the account in use;
- either account is suspended, silenced, deactivated, made staff, anonymized or deleted;
- the account changes its password or logs out of all devices;
- the browser logs out (this signs it out of every account it holds);
- the account's session runs out, the same as any login left unused for core's `maximum_session_age` (60 days by default). Each switch starts that account's session fresh, so this only happens to an account nobody switched to for that long;
- local logins are turned off, or DiscourseConnect is turned on;
- Dual login or Jtech Tools is switched off.

When one of these happens, each browser it affects is also signed out of every account it holds that the account in use can no longer reach, directly or through other accounts the browser holds. In the A, B, C browser above, unlinking A and B while A is in use signs the browser out of B and C. A cleanup runs every 15 minutes to catch the rest, so unused sessions also leave the accounts' device lists.

**Unlinking two accounts leaves their other links alone.** Browsers that use those links keep working. It also leaves the accounts' other sessions alone: the account a browser is using stays signed in. Anything made from a switched-in session (a user API key for an app, a Dumbcourse sign-in on another device) is an ordinary session of that account and stays. To sign an account out everywhere, use **Log out** on its admin page.

## Who can't be linked

Staff (admins and moderators), bots and the system account, staged, inactive, unconfirmed or unapproved accounts, suspended and silenced accounts, anonymous-mode accounts and anonymized accounts. There's no setting to allow any of these: a staff account in a link would let a member's browser become a staff session without the staff login checks.

## Security

- Adding an account always takes that account's own login: password, then two-factor or a security key if it has them. It uses the same per-address limits as the login page, plus 10 attempts an hour per member. The account added is always the one the browser asked for by id, and only if it is linked directly to the account in use, whatever name the browser sends.
- The browser keeps one session cookie, as usual. Each account it isn't using is held on the server as a session of its own that nothing can sign in with. Every switch issues new sessions for the two accounts it moves between and throws their old ones away, so an old copy of the cookie stops working.
- Every switch checks again, under lock, that the two accounts are linked, that both can use dual login and that the browser is the one that added the account.
- Switching only works in the browser that added the account, never with API keys, app keys or an admin impersonating someone.
- A switched-in session never counts as a fresh login, so changing the account's password, email or two-factor still asks for that account's password.
- Every link, unlink, sign-in, failed attempt, switch and log-out is in the staff action log (Admin → Logs → Staff actions), which only admins see.

## Who sees links

- Admins see every link in the tab and on each account's admin page.
- The account in use sees the accounts linked directly to it, by username, in its preferences and user menu. It needs that to add and switch. It never sees their other links.
- That means everyone who uses a shared account sees all of that account's links. In the example, the Work account's preferences list both Personal accounts, so my colleague and I each see the other's Personal username there. That can't be helped: whoever uses Work is Work. Link a shared account only where its users may know about each other.
- Nobody else sees links: not other members, not moderators, not apps. Core's own IP tools may already hint that accounts share a network.

## What it doesn't stop

Someone holding linked accounts could always log out of one and into the other. Linking makes that known to admins.

- **Mod elections** count two directly linked accounts as one person: they can't both hold a ballot or both run in the same election, and neither can rank the other. Accounts linked only through a third account, like the two Personal accounts in the example, are independent. Two accounts that both hold a ballot, or both run, in an unfinished election can't be linked until an admin sets one aside.
- Polls, likes, flags, reactions, dislikes and ad votes aren't limited. Link accounts knowing that.
- Suspending or silencing one account doesn't restrict the accounts linked to it. Restrict each if the person should be kept out.

## Good to know

- After a switch, this browser's push notifications go to the account in use.
- Each switch adds two "generate" rows to core's session log, which core keeps.
- Dumbcourse shares the browser's session, so it shows whichever account is in use. An open Dumbcourse tab isn't told about a switch, and Dumbcourse push devices get every held account's notifications.
- Lowering `dual_login_max_accounts` doesn't remove links already made; it only refuses new ones past the limit.
- Forums that sign in through DiscourseConnect can't use dual login.

## Settings

Admin → Plugins → Jtech Tools → **Dual login**. The full text of each setting is shown next to it in the admin.

| Setting | Default | What it does |
| --- | --- | --- |
| `dual_login_enabled` | `false` | Lets linked accounts stay signed in together in one browser and switch between them. |
| `dual_login_max_accounts` | `5` | The most accounts one account can be linked to. A browser holds at most this many plus one. |

[← All features](../README.md#features)
