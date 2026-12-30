# Membership manual

How membership works, for the people who run it: administrators, office staff, group secretaries and group admins. It explains the rules behind the pages. The [README](../README.md) is for developers.

**Contents**

1. [The main ideas](#1-the-main-ideas)
2. [Who can do what](#2-who-can-do-what)
3. [Reader groups](#3-reader-groups)
4. [Joining, renewing and changing](#4-joining-renewing-and-changing)
5. [How prices are worked out](#5-how-prices-are-worked-out)
6. [Paying](#6-paying)
7. [How members get into groups, and leave them](#7-how-members-get-into-groups-and-leave-them)
8. [Officers](#8-officers)
9. [Group admins](#9-group-admins)
10. [Newsletters and messages](#10-newsletters-and-messages)
11. [Reports](#11-reports)
12. [Your accounts](#12-your-accounts)
13. [Setting up a new organisation](#13-setting-up-a-new-organisation)
14. [Through the year](#14-through-the-year)
15. [Common questions](#15-common-questions)

## 1. The main ideas

| Word | What it means |
|---|---|
| **Reader** | Anyone with an account on the website. Not every reader is a member. |
| **Member** | A reader with an active subscription: paid, not cancelled, and running today. |
| **Subscription** | What a member chose for a period, usually to 31 December: a level, groups, add-ons, the magazine. |
| **Order** | What a subscription costs, line by line, and when and how it was paid. A subscription is paid when its order has a paid date. |
| **Friend** | Someone registered as a friend of a group they haven't joined yet. Only if group friends are switched on. |
| **Reader group** | A list of readers. Groups decide who sees restricted pages, who gets messages, and what a subscription can include. |
| **Home page of a group** | The page chosen as "Group home page" when editing a group. Its page fields name the group's officers and group admins. |

**Subscriptions and groups are separate records.** A subscription says what someone paid for. Their groups say what they can see and receive. Paying updates the groups, but a subscription running out doesn't ([section 7](#7-how-members-get-into-groups-and-leave-them)).

## 2. Who can do what

| | Where they work | What they can do |
|---|---|---|
| **Administrator** | Radiant's admin, under Readers | Everything here: settings, readers, groups, applications, subscriptions, orders, products, reports, Xero (if installed) |
| **Group's secretary** | The group admin pages | Everything a group admin can, plus choosing the other group admins and handing on the role |
| **Group admin** | The group admin pages | See, download and message the group's members, change their contact details, and give officer roles other than secretary. Register and remove the group's friends |
| **Member** | Their account page | Change their own details and email address, and buy, renew, change and print their subscription |

A reader in the **secretaries group** (`membership.secretary_group_id`) can also register new people while signed in. The new person's account is active straight away. Anyone else who is signed in and opens the registration page is sent to update their own details.

A group admin doesn't need a login to Radiant's admin. Editing the group's web pages does need one, and is set up separately with the page permissions extension.

## 3. Reader groups

Groups are arranged in a tree under **Readers → Groups**. The settings say which groups have a special meaning, by id:

| Setting | The group |
|---|---|
| Members group | Every member with an active subscription is in it. Everything a subscription can include is below it. |
| Secretaries group | Everyone who is secretary of any group. Needed only if your groups have secretaries. |
| Member roles group | A heading. Each group below it, such as Councillors, is listed as a role in the members report. |
| Newsletter group | Readers who have said yes to newsletters. |
| Registered group | Everyone with an account who isn't a member yet. They join it when they confirm their email address, and leave it when they become a member. |
| Past members group | Readers who once paid but have no active subscription. |
| Non-renewed members group | Readers whose subscription ended last year and who haven't renewed. |
| Resigned group | Readers who have resigned. Staff put them here. |

The last five go **outside** the members group.

**Below the members group,** a group with no groups under it is one that members can choose, with its own yearly levy. A group with others under it is only a heading. For example:

    Members                 (the members group)
      Branches              (a heading)
        North               (can be chosen)
        South               (can be chosen)
      Special interest      (can be chosen)

The magazine's delivery groups are the exception: they follow from the magazine choice.

### Friends groups

With **Group friends** switched on, a group can have a friends group below it, such as *North Friends*. It's for people who are interested but haven't joined. To add one, an administrator opens the group's page and presses **Add a friends group**. It can be renamed.

- **It doesn't make its group a heading.** Members can still choose North, and never see North Friends as a choice.
- **Someone is a friend of a group or a member of it, never both.** Joining ends the friendship, whether they pay for a subscription or an administrator puts them in the group.
- **A past member can't be a friend again.** Once their subscription has ended they're a past member, and are messaged as one.
- **It goes by group.** A member of North can be a friend of South.
- **Being a friend gives no access to members' pages.** To let friends see a restricted page, add the friends group to it, and to any restricted page above it.

### Listing groups on a page

The **group lists** setting on **Readers → Settings** makes page tags that list the groups directly below another, such as every branch. Write one list to a line: a name in small letters, then the id of the group above them, as in `branches = 202`. Like the officer tags in section 8, these are your organisation's own, so they aren't under **Available Tags**.

| Tag | What it does |
|---|---|
| `r:branches:each:group` | Repeats what's inside it for each branch, in order of name. Friends groups are left out |
| `r:branch:group` | One branch, by its id: `<r:branch id="203"><r:group:name /></r:branch>` |

Choose a plural name, since the tag for one group is its singular: `teams` gives `r:teams` and `r:team`. If another tag already has the name, that tag stays as it is.

Every branch with its secretary:

```html
<ul>
  <r:branches:each:group>
    <li><r:name /><r:secretary>: <r:reader:name /></r:secretary></li>
  </r:branches:each:group>
</ul>
```

To list them backwards, put `order="desc"` on `r:branches:each`: `<r:branches:each order="desc"><r:group:name /></r:branches:each>`.

## 4. Joining, renewing and changing

**Registering** (`/account/register`) makes an account, not a membership. It asks for a name, email address and password only, with a ticked newsletter box if there's a newsletter group. Then:

1. they go to their account page, which asks them to check their email;
2. the link in the email confirms their address. That puts them in the Registered group, and in the newsletter group if they left the box ticked;
3. their account page then has a **Become a member** link.

**The words above the form** are yours to change: **Registration page words** in Readers → Settings. If it's blank, a sentence says that registering is free.

Someone who registers with an address that already has an account gets links to sign in or reset their password. Older addresses for the form, such as `/become-a-member`, go to it.

**Signing in without a password.** Below the password box, the sign-in page offers **Email me a code**. The member gives their email address, is sent a six-digit code, and types it in. A code works once, for 15 minutes. If nothing arrives, they should look in their junk folder, and check it's the address they joined with: the page doesn't say whether an address has an account. To turn this off, untick **Let readers sign in with an emailed code** in the Readers settings.

**Members who also log in to the admin** usually have one password for both. If they set a new one from the "Forgotten your password?" email, only their member password changes. To make both the same again, change the password in the admin.

**The menu at the top** of the account pages, "Hello Ann Smith. Dashboard | Contact details | Email and password | Logout", comes from the `r:hello_or_blank` tag in the site's layout. It adds Directory if the member directory is on.

**A member's account** (`/account`), the dashboard, shows their membership (subscription and invoices, or how to become a member), then their contact details and groups. With the forum, their latest posts follow. **Update your contact details** changes their name, phones, address, photo and newsletter. **Change your email address or password** is separate, and asks for their current password. Members who have forgotten their password use "Forgotten your password?" on the sign-in page.

**Country.** The address forms have a list of countries. Set **Country for new addresses** in Readers → Settings so it starts with yours.

**Closing registration.** The page says "Registration isn't open yet" while **Allow registration** is off in Readers → Settings, or until the website address is set and there's an activation email (a message sent for "activation"). Secretaries can still register people, once the website address is set. The page for a new subscription says "Subscriptions aren't open yet" until a level is offered.

**Buying a subscription** (`/subscriptions`) runs from today to 31 December. Someone with a running subscription can't buy another; they renew or change it.

**An unpaid subscription is reused.** If someone starts to buy but doesn't pay, buying again changes that same subscription and order, so there is never a second invoice. They can also cancel it.

**Renewing** offers the same choices again: for next year if a subscription is running, or for this year if it has ended.

**Changing part-way through** ("add features") makes a new subscription from today to the same end date. The member pays the new price less a credit for the unused part of the old one. The old subscription is cancelled when the new one is paid. Contributions, shop products and card surcharges aren't credited.

**A paid subscription that's running can't be cancelled** by the member.

Administrators can do the same for any reader from the reader's edit page or **Readers → Subscriptions**.

### Member numbers

Everyone in **Readers** has an ID, which never changes. That's their member number too: it's on their account page, invoices and payment references, and in the reports.

If your organisation numbers its members itself, turn on **Members have their own numbers** in **Readers → Settings**, or answer Yes in the guided setup. Then:

- each person has a member number as well as their ID, and the member number is the one they see;
- an administrator can type someone's number on their page in **Readers**. Left blank, it's the next number;
- new people get the next number, and a number that's been used isn't given to anyone else;
- people who were there before you turned it on get theirs when their details are next saved, or with their next subscription.

Officers' and group admins' page fields always use the ID, not the member number.

**Member number label** is what your members' numbers are called, such as "Member ID".

### Two settings that decide how people join

They're under **Registering, joining and paying** in Readers → Settings:

| | New members need approval: **off** | New members need approval: **on** |
|---|---|---|
| **Take subscription payments: on** | They choose a subscription and pay on the website | They apply. Once approved, they choose a subscription and pay |
| **Take subscription payments: off** | They fill in a short form and become a member. If there's something to pay, they're emailed an invoice | They apply. Once approved, they become a member, or are emailed an invoice if there's something to pay |

With payments off, members can't buy, change or renew by paying on the website, and invoices don't offer it. The office still has subscriptions, orders and invoices, and a subscription costing $0 counts as paid at once.

### Postal addresses

**Postal address needed**, under **Registering, joining and paying** in Readers → Settings, says who has to give one. The guided setup asks this too.

| Choice | Who has to give an address |
|---|---|
| **From every member** | Everyone who joins. Choose this if your rules or the law say you must have it |
| **Only to post them a magazine** | Everyone, if every member is posted your magazine. If members choose whether to have it, only those who do. Nobody, if you have no magazine or it's electronic |
| **From nobody** | Nobody |

Anyone can give an address, whichever you choose. Registering never asks for one, and a friend of a group doesn't need one.

**When it's asked for.** People give it when they join, or on the subscription form when they choose a magazine that's posted. Members who have none are asked when they renew. Until then they can still change their other details.

**Who you don't have one for.** Readers → Reports has **Members with no postal address**, with their email addresses and phone numbers. It appears when someone has to give one.

A renewal that somebody else pays for, or that you make with **Renew everyone**, goes ahead without an address. So check the report afterwards.

### Applications

**Become a member** opens a short form. It asks for their phone and address, why they'd like to join and, if **Membership rules page** is set, to agree to the rules. The office is emailed, and the application waits in **Readers → Applications**, where only administrators can decide it.

- **Approve,** with payments off, shows the amount to charge, which you can change. For $0 they're a member at once. Otherwise they're emailed a link to their invoice, and become a member when you mark the order paid.
- **Decline** lets you give a reason, which is sent to them. They can apply again.

Someone whose membership ended this year or last year renews without applying again. After missing a whole year, or resigning, they apply as a new member would.

### Renewing when payments are off

**Readers → Subscriptions** has two buttons. Each first shows who is included and asks you to go ahead. People who have resigned or already renewed aren't included.

- **Email members to renew** sends each member a link to a page with a **Yes, renew my membership** button.
- **Renew everyone** renews them all at once, without asking them. Where there's something to pay, each is emailed a link to their invoice.

The page also lists members to contact by post, with their form or invoice to print.

## 5. How prices are worked out

A subscription's price is the total of:

- **its level**, such as small or large. With levels switched off, there is one level and nobody is asked;
- **add-ons**, either optional or required for everyone (such as an admin levy);
- **the levy of each group** they choose;
- **the magazine**, if there is one;
- **a contribution** to a fund, if switched on;
- **shop products**, if any;
- **the card surcharge**, only when paying online.

**Part years.** Yearly prices are charged by the quarter. The quarter days are 15 February, 15 May, 15 August and 15 November, and each one still to come before the subscription ends costs a quarter of a year. So joining in January costs a full year, and in June costs half. **From 15 November, nothing is left to charge for the rest of that year,** so a subscription bought then costs nothing and is marked paid.

**Main group.** If switched on, each member chooses one of their groups as their main group, such as a main branch. Its levy can be free for life members, and the admin levy goes to that group's accounts.

**Special cases** are codes on a reader's record, such as life member. The settings list the codes and say what each makes free: level and add-on fees marked free for life members, the main group's levy, all group levies, or the magazine.

**The magazine** is priced in one of three ways: *flat* (one copy at one price for every member), *tier* (they choose where it's sent and how many copies), or *optional* (as tier, but only if they want it).

**An electronic magazine** has one price for everyone. Set **Posted or electronic** to Electronic, under Magazine in Readers → Settings. Every member gets it, or with *optional* pricing only those who choose it. Nobody is asked where to send it or how many copies, nobody needs an address for it, and there's no deliveries report. Choose a reader group as the **Electronic magazine group** and people are put in it once they've paid, so you can send the magazine to that group.

If you change a magazine from posted to electronic, people who chose it keep it when they renew. After changing either way, re-apply the subscription groups so everyone is in the right one.

## 6. Paying

| How | What happens |
|---|---|
| **Online by card** | The member goes to the payment provider and comes back. The order is marked paid at once, their groups are updated and the office is emailed. |
| **Direct credit or post** | The member prints a form with the bank account. The order stays unpaid until staff record the payment. |
| **Recorded by staff** | In **Readers → Orders**, enter the paid date and payment method and save. The member's groups are updated. |
| **Recorded in Xero** | The payment sync marks the order paid and updates the member's groups. |

Other rules:

- An order is paid online only once, and only if the amount matches. Otherwise it's left for the office to look into.
- An order that costs nothing is paid straight away as "NoCharge", and the member gets their groups. It isn't sent to your accounts.
- **A receipt is emailed** when you mark an order over $0 as paid, with a link to print it. Untick **Email a receipt** on the order's page if you don't want it sent.
- **Invoices** are headed "Tax Invoice" if the tax number is set in Settings, and "Invoice" if not. They show the date the invoice was made, and your bank account from Settings.
- An order paid online can't be deleted. Deleting any other order deletes its subscription too.
- A paid contribution that the member asked to have treated as a donation gets a receipt by email.
- The office is emailed when a paid order has products to post.

## 7. How members get into groups, and leave them

**When an order is paid,** by any route, and its subscription is running, the member is:

- put in the members group, the groups they chose and their magazine group;
- taken out of the past members, non-renewed, resigned and Registered groups, and the friends of any group they joined.

**A renewal paid early changes nothing yet,** because next year's subscription hasn't started. If it includes different groups, the member gets them when groups are re-applied in the new year.

**When a subscription runs out, nothing happens by itself.** The person stays in their groups, still sees members' pages and still counts as a current member on the group admin pages.

**The "Re-apply subscription groups" button** puts this right. It's at the foot of Membership administration on **Readers → Settings**. For every reader except those in the resigned group, it:

1. takes them out of the members group, every group below it and the magazine groups;
2. puts them in the past members group if they ever paid;
3. if they have an active subscription, puts them back in the right groups and out of the status groups;
4. rebuilds the non-renewed members group.

Friends stay friends, unless they've joined the group or are past members of it.

It then lists every change. **It also removes anyone who was put in a members' group by hand without a subscription that includes it.** Groups outside the members group are left alone, apart from the status groups above. Someone whose membership has lapsed goes to the past members group, not back to Registered.

Use it after the new year, once most renewals are in.

**The button is hidden until someone has paid for a subscription.** Without subscriptions, it would only empty the groups. Once the first one is paid it appears, so if your members were put in their groups by hand, **don't press it until they all have subscriptions.**

**When someone resigns,** staff put them in the resigned group and take them out of their other groups, because the button leaves resigned readers as they are.

## 8. Officers

An officer always belongs to a group: the president *of North branch*. Three things work together, joined by the role's name:

| What | Where | What it says |
|---|---|---|
| **Group roles setting** | Readers → Settings | Which roles groups can have, such as `president` |
| **Page field** | The group's home page | Who has the role in this group: `president_reader_id`, holding a reader's id |
| **Page tag** | Any page | Shows them: `<r:group id="12"><r:president:reader:name/></r:group>` |

- **Each role has one person** in each group.
- **The setting never says who the officers are.** Only the home page does.
- With the role in the setting but no field, the tag shows nothing. With a field but no role in the setting, the tag shows an error.
- **Groups that share a home page share their officers** and group admins.
- Write field names in small letters, exactly as the role's name followed by `_reader_id`.

**A group for everyone with a role is optional.** An organisation might keep a Presidents group for the presidents of all its branches, to message them together. Adding its id to the setting, as in `president = 216`, keeps it up to date from the group admin pages: a new president joins it, and the old one leaves unless they're president of another group.

- Being put in the Presidents group by hand doesn't make someone a group's president.
- Changing the field on the home page doesn't change who is in the Presidents group.

**Only current group members can be given a role.** Officers who leave the group keep their role until someone changes it.

### Showing officers on a page

Each role in the group roles setting makes a page tag of the same name. These tags are your organisation's own, so they're explained here and not under **Available Tags**.

| Tag | What it does |
|---|---|
| `r:president` | Shows what's inside it, but only if the group has a president |
| `r:president:reader` | The president, as a reader. Add any of the reader tags, such as `r:president:reader:name` |

They work the same for every role: `r:secretary`, `r:treasurer` and so on.

**They must be inside a group's tag,** since an officer belongs to a group. On a group's own home page that's `<r:group>`. On any other page, say which group: `<r:group id="12">`. Outside one, they show an error.

The officers of one group, leaving out any role nobody has:

```html
<r:group id="12">
  <r:president><p>President: <r:reader:name /></p></r:president>
  <r:secretary><p>Secretary: <r:reader:name /></p></r:secretary>
</r:group>
```

**Anyone who can open the page sees what these tags show,** so think before adding an officer's email address or phone number to a public page.

### Showing members something different

`r:if_member` shows its contents only to members who are signed in, and `r:unless_member` only to everyone else. They work on any page, public ones too:

```html
<r:if_member>Welcome back.</r:if_member>
<r:unless_member>Join us, or log in.</r:unless_member>
<r:if_member group="12">Your group's news is below.</r:if_member>
```

- **On its own**, the tag means the members group, chosen under **Readers → Settings**, on every page. People who have only registered, past members, and people who are only in a group below it aren't counted.
- **With `group`**, it means that group. Give its name or its id. The id keeps working if the group is renamed. For more than one group, put commas between them, as in `group="12, 15"`: it means people in any of them.
- **For anything confidential, use a private page.** The tag changes what a page shows, but doesn't protect it or the pages below it.
- **In an email** it's about the person the email is to. A page included in a group's message shows what someone not signed in would see.

### Showing what membership costs

These show prices from the settings, so you never have to retype them:

```html
<ul>
  <r:membership_levels:each><li><r:name />: <r:price /></li></r:membership_levels:each>
  <r:membership_charges:each><li><r:name />: <r:price /></li></r:membership_charges:each>
  <r:group id="12"><r:if_levy><li><r:name /> levy: <r:levy /></li></r:if_levy></r:group>
</ul>
```

- **`r:membership_levels:each`** goes through the membership levels on offer.
- **`r:membership_charges:each`** goes through what's added to every membership, such as an admin levy. Optional add-ons aren't included.
- **`r:levy`**, inside a group's tag, is the group's yearly levy. It's 0.00 if the group is free, and blank if the group has no levy, which means members can't choose it.
- **`r:if_levy`** shows its contents only if there's something to pay, and **`r:unless_levy`** only if there isn't.

Levels and charges also have `r:description`. All are full prices for a year: someone who joins part way through a year, or has a special case, may pay less.

## 9. Group admins

A group's admins are **its secretary**, always, and **anyone on its list**, the `group_admin_access_reader_ids` field on the group's home page. The other officers have no extra access.

Their pages are at `/group_admin/` followed by the group's id, and are linked from their account page under "Groups you administer".

### What they see

| List | Who is on it |
|---|---|
| **Current members** | Everyone in the reader group now |
| **Past members** | Anyone whose subscription included the group and ended by the end of last year, and who isn't in the group now |
| **Last year's members** | The same, for subscriptions that ended last year |
| **Friends** | The group's friends, if it has a friends group |

Each list can be downloaded, and its email addresses copied.

### What they can change

Under **Edit**, for anyone on those lists: name, postal address, phones, notes and the newsletter box. They can't change an email address; members do that themselves.

| Role boxes | Secretary | Other group admins |
|---|---|---|
| President, treasurer and other officers | Yes | Yes |
| Secretary | Yes | No |
| Group admin | Yes | No |

### Friends

**Register a friend** makes an account for someone new. They're active straight away, are put in the group's friends, and get an email with a link to choose their password. The box "They've agreed to receive newsletters" is ticked to start with; untick it if they haven't.

- **Someone already registered can't be added this way.** An administrator ticks the friends group on their page in Readers.
- **To remove a friend,** open **Edit** beside them and press **Remove from friends**. Their account stays. Only an administrator can add them back.
- **Friends can't be given roles.**

### Handing on the secretary role

1. The secretary opens the group admin page.
2. They click **Edit** beside the person taking over, who must be a current member.
3. They tick **Secretary** and save.

The new secretary has the group admin pages at once. The old one loses them and is taken to the group's home page, unless they're also on the group admin list. To stay a group admin, the secretary ticks **Group admin** on their own page first.

The secretary's box can't simply be unticked, so a group isn't left without one.

**If a secretary leaves without handing over,** an administrator edits the group's home page and changes `secretary_reader_id`.

### The two protected fields

Only administrators can add, change or remove `secretary_reader_id` and `group_admin_access_reader_ids` on a page. Anyone else who can edit the page can change the rest of it; these two are left as they were. To set up a group's first secretary, an administrator:

1. chooses the group's home page, on the group's edit page;
2. adds the field `secretary_reader_id` to that page, holding the secretary's reader id (the ID column in **Readers**).

## 10. Newsletters and messages

**The newsletter group is the one opt-in.** Members change it on their account page; staff and group admins can change it for them.

**Administrators** send messages from **Readers → Messages**. As well as everyone or selected groups, they can choose selected groups and then only:

- those subscribed to the newsletter;
- current members (with an active subscription);
- current members and non-renewed members;
- those who haven't turned off renewal emails or already paid for next year.

**Group admins** message their own group's current, past or last year's members, or its friends:

- With a newsletter group set, only people in it get the message. The group's admins always do. Without one, it goes to everyone on the list.
- Replies go to the group admin who sent it.
- A message can include one of the group's pages, such as a newsletter. It's sent as a visitor who isn't signed in would see it. A message to friends can't include a page that only members can see.
- Each message is sent once.

**Tags in messages.** "Available Tags", under the message, lists every tag you can use and what it does. The first ones work only in messages. For example, `<r:recipient:subscription_invoice_link />` gives each person a link to their own invoice.

**Newsletters end with an unsubscribe link.** It's in group admins' messages, and in administrators' messages sent to "Selected groups who are subscribed to newsletter". No other email has it.

- It opens a page with an **Unsubscribe** button. Pressing it takes the person out of the newsletter group at once, without signing in. Gmail and some other email programs show an unsubscribe button of their own, which does the same.
- They can subscribe again on their account page.
- **It doesn't stop messages that go by group,** such as an administrator's message to everyone or to selected groups. A group admin also still gets their own group's messages, and has no link in them if they aren't subscribed.

**People without an email address** are given a made-up one at the placeholder domain, such as `1234@example.org`. They're left out of group admins' emails and renewal reminders, and their renewal forms are printed instead.

## 11. Reports

**Readers → Reports** has downloads for spreadsheets. Some appear only when their settings are filled in.

| Report | What it lists |
|---|---|
| Members | Everyone with a membership status, with details, groups and special cases |
| Payments | Every paid order |
| Allocations | Every line of every paid order |
| Expiries | Subscriptions that ended in the past year and weren't renewed |
| Past members ("Readers who never had a subscription but have member only groups") | People with no active subscription who are still in a members' group |
| Renewal opt-outs | Members who don't want renewal emails |
| Magazine deliveries | Who to post the magazine to, and how many copies. Only for a magazine that's posted |
| Members with no postal address | Members you need an address for and don't have one, with how to reach them |
| Newsletter selection | People in one group who are also in any of some others |
| Active subscriptions by main group | A count for each main group |

**Check the past members report before re-applying groups:** it shows who the button would take out.

## 12. Your accounts

Orders can go to your accounting system by themselves. Each system has an extension of its own, which whoever looks after your website installs. There's one for Xero. Without one, nothing about accounts appears, and you record payments on each order yourself.

### Xero

- **Orders go to Xero as invoices** when they're made. One that couldn't be sent waits on **Readers → Xero**, with a button to send it.
- **Payments come back** through the payment sync, run by a button or a weekly scheduled job. An order is marked paid once its invoice is fully paid.
- **The payment method** comes from the bank account the payment went into, by a setting. Other accounts count as Credit Card.
- **Account codes** belong to each level, add-on, group levy and product, with a second code for payments in advance.

## 13. Setting up a new organisation

Open **Readers → Setup**, first in the menu. The guided setup asks what your organisation needs and makes it for you. The Setup page then checks that nothing's missing, and opens registration.

### The guided setup

Press **Start the guided setup**. It asks one question at a time:

- **About you**: your organisation's name, and how people reach you
- **How people join**: whether membership is free, paid for on the website or paid by an invoice you send, whether someone approves each person, your page of rules, whether your members already have numbers, and whether they have to give a postal address
- **Membership levels**: one kind or several, their names and prices, and anything extra that's added to every membership each year
- **Groups**: what you call them (branches, regions, teams, interest groups or your own word), how many, their names, and each one's home page. You can have more than one kind
- **Keeping in touch**: email newsletters, the emails people get when they register, and your magazine
- **Getting paid**: bank transfer or card, tax, what your accounts need to know, and donations
- **How it looks**: the layout of members' pages

Each answer decides what's asked next, so a small free club has only a few questions. As you type prices, the box at the side shows what a new member would pay. Your answers are kept if you stop, and you can go back and change any of them.

**Naming many groups at once.** Type how many you have and that many boxes appear, or paste a list with one name to a line.

**Home pages.** For each group, choose one:

- **Make pages for me** makes two pages. The public one says what the group is, what it costs and how to join, for you to add to. The private one below it is for the group's members.
- **Use a page I have** makes a page of yours the group's home page. Who can see it doesn't change.
- **Same as another group** shares the home page of another group you've named, even one whose pages aren't made yet. A team and its coaches might share one.
- **None yet** leaves it for later.

Groups that share a home page share its officers and group admins too, because they're named on that page. One secretary then looks after both groups. They share the members' area below it too, and both see the link to it. To keep a group out, untick **Its members can open that page's members' area too**. Setup remembers that until you tick it again. Setup offers this for groups that share a home page already, so check the list at the end. A page that's only for some other group, such as a committee, stays as it is. If a group needs its own secretary, choose **Make pages for me**.

You then choose which of the two is the home page. That's where links to the group go, and where its officers are named.

| | Public page as home | Private page as home |
|---|---|---|
| **A member** | Sees a link to the private page | Goes straight to the private page |
| **Anyone else** | Sees what the group is and how to join | Is asked to log in, or told it's for members |

A member who isn't in the group sees a link to add it to their membership if they pay on the website. Otherwise the page asks them to contact you.

You can choose a different home page for a group later, here or under **Readers → Groups**. The old page stays. The group's officers are kept with its home page, so enter them again on the new one.

**Where new pages go.** The members group gets the same two pages: a public **Members** page, and a private **Members' area** below it. The setup asks which is its home page. Someone in several groups goes to only one home page when they sign in, which is usually this one. Below the Members page goes a page named after your word, such as Branches, and each group's pages are below that. If you have a page at `/members/`, or the members group has a home page, it uses those.

If people pay, a group's public page lists what joining costs: the membership levels, anything added to every membership, then the group's own levy. A member who isn't in the group sees only the levy. These are [tags](#showing-what-membership-costs), so the page keeps up when you change a price. A public page can take about five minutes to catch up.

New pages are drafts, which members can't see, unless you choose to publish them. Each has only a line or two, for you to finish under **Content**.

**Levies and main groups** are asked about only when people pay on the website, because that's where members choose their groups. Otherwise an administrator puts each person in their groups, under **Readers**.

**Officers.** Choose which ones your groups have, such as secretary and president. Tick **Something else** to type your own, one to a line. They're named on a group's home page, so each group with officers needs one. You choose the people later, once they've joined and are in the group. A group for secretaries is made only if your groups have them.

**Email newsletters.** These go to people's email addresses, not by post. Say yes and people see a box to tick for them when they register. The setup makes the group they go into, or uses one you have if you type its name.

**People who've registered but haven't joined** are always kept in a group of their own, called Registered, until they join. You can write to them from **Readers → Messages**, and nothing is sent to them unless you do. Not all of them have asked for newsletters. To send only to those who have, use **Selected groups who are subscribed to newsletter**.

**Emails.** The activation, password and welcome emails are written for you, with your organisation's name in them. Change them if you like, but keep the link in the first two. Clear the welcome email's subject and message if you don't want one. An email you have already is shown with a link, and you change it under **Readers → Messages**.

**The magazine** is asked about when people pay on the website, as they choose it on the subscription form. Say whether it's posted or electronic. An electronic one has one price. If only some members get it, or people can get it without joining, the setup makes a group for them, so you can send it to them.

For a posted magazine, members can all pay one price, pay by where it's posted, or choose whether to have it. You then list the areas you post it to. An area has a price if members pay by area, or if people can get the magazine without joining.

**Getting paid** has fewer questions if you send your own invoices: your bank account, and tax. Paying by card appears only if the website has an extension for a card payment company. Check the law where you are before adding a surcharge. Account codes, your financial year and the date to send invoices from are asked for only once an accounting system is connected.

**Taking cards.** To take card payments on the website:

1. Choose for people to pay on the website, under **How people join**. Cards can't be used for invoices you send yourself.
2. Open a merchant account with a card payment company that has an extension for Radiant, such as Windcave. They give you a username and a key.
3. Whoever looks after your website installs that company's extension, and puts the username and key in the site's credentials. Don't type them in Radiant or send them by ordinary email.
4. Go back to **Getting paid** and choose **Card**.

**Connecting Xero.** Invoices then go to your accounts by themselves. This needs the Xero extension:

1. Whoever looks after your website installs the extension and creates an app at developer.xero.com. The **Getting paid** page shows the redirect URI it needs.
2. They put the app's client id and secret in the site's credentials.
3. Go to **Readers → Xero** and sign in to Xero, as someone who can use your organisation's accounts.
4. Go back to the guided setup. It asks for the account code for each thing people pay for, and your financial year.

You can finish the setup without either and add them later.

Nothing is made until the end. **Check and create** lists everything first, with a Change link beside each part. **Go ahead** then makes your levels, groups, pages and emails, and saves the settings, all together.

### Changing something later

Open the guided setup again to change what you have, or to add to it. The Setup page has a button for each part you've reached, with a tick if it's finished, so you needn't start from the beginning. Choose **Check and create** at the side when you've made your changes.

- **Groups** lists each kind of group you have. **Change** opens its groups' names, descriptions, home pages and levies, and lets you add more. **Add another kind of group** adds a new kind.
- **Membership levels** shows each level's name, who it's for and its price. Make the number bigger to add another.
- Your other answers come back as they are now.

The Setup page says if you have changes that haven't been made yet, and **Check my changes and finish** takes you to them.

**Check and create** then lists only what's changing, with what it is now beside it. A new price doesn't change orders already made.

Answering no to newsletters, the magazine or donations turns them off. The newsletter group stays, with the people in it, and so do the magazine's areas.

It never removes a group, level, page or email, as members may be using it. Do that under **Readers → Groups**, **Readers → Settings** and **Content**. To rename a kind of group, such as Branches, go to **Readers → Groups**.

### Opening registration

Once you've pressed **Go ahead**, the Setup page has four more sections:

| Section | What it does |
|---|---|
| **Check** | Lists what must be put right before registration can open, and things worth a look, such as home pages that are still drafts. Each has a link to the place to change it |
| **Send yourself a test** | Sends the activation, password or welcome email to you, and nobody else |
| **Secretaries** | Names each group's first secretary, by email address. It's there only if your groups have secretaries |
| **Open registration** | Lets anyone register. The button appears once nothing is missing |

**Registration stays closed until you open it here.** A site that's already open stays open. To close it later, untick Allow registration under **Readers → Settings**.

**Secretaries come later.** Only someone who has registered and is in the group can be its secretary, so come back once your first members have joined. Groups that share a home page share its secretary. After that, the secretary hands the role on.

**Passwords and keys** for payments and your accounts are never entered here. Whoever looks after the server puts them in the site's credentials.

Before you tell people about it, register as a new member yourself, buy a subscription, record its payment, and check the groups.

Everything Setup saves is in the ordinary settings, under **Readers → Settings**, with the ones it doesn't ask about, such as special cases. That page also lists anything that doesn't fit together, such as a surcharge with no account.

## 14. Through the year

| When | What to do |
|---|---|
| **Any time** | Decide applications, record payments, send waiting orders to Xero, and run the payment sync |
| **Before renewals** | Check prices for next year |
| **November** | If you take payments on the website, send the renewal reminder. It is **not automatic**: someone runs a command on the server, or schedules it. List who would get it first, because sending twice reminds people twice. |
| **December or January** | If you don't take payments on the website, email members to renew, or renew everyone, from **Readers → Subscriptions** |
| **November or December** | Print renewal forms for people who have no real email address or turned off renewal emails, from **Readers → Print Subscriptions** |
| **Early in the new year** | Check the past members report, then re-apply subscription groups |
| **When officers change** | The secretary updates the roles on the group admin pages |

The reminder goes to members whose paid subscription ends this year, except those who have paid for next year, turned off renewal emails, or have no real email address.

## 15. Common questions

**Someone paid but can't see members' pages.** Check their order has a paid date and that the subscription is running today. If it's a renewal paid last year, re-apply subscription groups.

**Someone's subscription ended but they still see members' pages.** Groups change only when they're re-applied.

**Someone ticked as a friend didn't stay one.** They're a member or past member of that group.

**Someone can't be given a role.** They must be in the group now. Past members have no role boxes.

**A group admin can't open their pages.** Check the group has a home page, and that their reader id (the ID column in **Readers**) is in one of its two fields.

**An officer tag shows an error.** Add the role to the Group roles setting.

**An officer tag shows nothing.** Check the field on the group's home page: its name, and that it holds the id of a reader who exists.

**Someone isn't getting group messages.** Check their newsletter box and their email address.
