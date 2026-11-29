# Founders Nook – going live with Supabase

Founders Nook is one file, `index.html`. With the two settings at the top left empty it runs as an offline preview. Fill them in and the same file becomes the live, shared app: real accounts, one database for every chapter, file uploads and live updates.

You need three free accounts: **Supabase** (database, sign-in, file storage), **GitHub** (hosting through GitHub Pages, like BayaniHan Hub) and, optionally, **Google Cloud** (for "Continue with Google").

---

## 1. Create the Supabase project

1. Go to <https://supabase.com>, sign in and click **New project**.
2. Name it `founders-nook`, set a strong database password (save it somewhere safe) and pick the region closest to the Philippines, such as **Southeast Asia (Singapore)**.
3. Wait about two minutes for the project to start.

## 2. Create the tables and security rules

1. In the project, open **SQL Editor → New query**.
2. Paste the whole contents of `schema.sql` and click **Run**. It should finish with "Success. No rows returned".
3. This creates:
   - **Tables:** chapters, profiles, contacts, startups, open roles, applications, posts, submissions, traction, documents, notifications, the audit log and app settings.
   - **Row Level Security rules.** These decide who can see and change what. Private documents, for example, are visible only to the startup's team, its chapter officers and the Regional Council.
   - **A private file storage bucket** called `files`, with a 25 MB limit per file.
   - **Live updates** for every table.
   - **The three starter chapters:** NCF, CSPC and ParSU.

You can run `schema.sql` again later, for example after an update. It doesn't delete your data.

## 3. Connect the app

1. In Supabase, open **Project Settings → API** (or **API Keys**). Copy:
   - the **Project URL**, such as `https://abcdefghijkl.supabase.co`
   - the **anon** or **publishable** key, which starts with `eyJ…` or `sb_publishable_…`
2. Open `index.html` in a text editor. Near the top of the `<script>` you'll find:
   ```js
   const SUPABASE_URL='';
   const SUPABASE_KEY='';
   ```
   Paste your two values between the quotes and save.

The anon/publishable key is meant to be public. It's safe inside a website because the Row Level Security rules protect the data. **Never** put the `service_role` or secret key in the website.

## 4. Put it online with GitHub Pages

1. On GitHub, create a new repository, for example `founders-nook`.
2. Upload `index.html` (and `schema.sql` and this guide if you like) and commit.
3. Open **Settings → Pages**. Under "Build and deployment", choose **Deploy from a branch**, select `main` and `/ (root)`, then **Save**.
4. After a minute the site is live at `https://<your-username>.github.io/founders-nook/`.

## 5. Tell Supabase where the site lives

In Supabase, open **Authentication → URL Configuration**:

- **Site URL:** `https://<your-username>.github.io/founders-nook/`
- **Redirect URLs:** add the same address.

Without this step, email confirmation and password-reset links won't open your site.

### Optional: Continue with Google

1. In Google Cloud Console, create an **OAuth client ID** (type *Web application*).
2. Under "Authorized redirect URIs", add the callback URL that Supabase shows under **Authentication → Providers → Google**.
3. Paste the Google Client ID and secret into that Supabase page and switch the provider on.

## 6. Make yourself the first Regional Council admin

1. Open your live site, click **Join SFA** and register with your own email. Confirm the email if asked, then log in.
2. In Supabase **SQL Editor**, run the following, with your email in place of the example:
   ```sql
   update public.profiles
     set data = data || '{"role":"radviser","status":"active","ch":null}'::jsonb
     where id = (select id::text from auth.users where email = 'you@example.com');
   ```
3. Reload the site. You now see the **Manage** and **Admin** menus.

## 7. Set up the association

- **Admin → School years:** check that S.Y. 2026–2027 is current.
- **Admin → Chapters & schools:** edit NCF, CSPC and ParSU, upload logos and add more schools.
- Ask chapter advisers and presidents to register. Then go to **Manage → Users**, click **Manage** on each person and set their role to *Chapter Adviser* or *Chapter President*, with status *Active*.
- From then on, chapter officers approve their own members and startups.

---

## How the free plan fits

- **Cost:** free. You can have two active free projects.
- **Space:** a 500 MB database and 1 GB of file storage. That's plenty for several chapters. Logos and photos are shrunk before saving, and documents are limited to 25 MB each.
- **The one catch: pausing.** Supabase pauses a free project after a week with too little activity. During a semester break the site would then show "Couldn't connect" until someone clicks **Resume project** in the Supabase dashboard. Nothing is lost. You have three options:
  - Resume it by hand when it happens.
  - Upgrade to the Pro plan (from US$25 a month), which never pauses.
  - Add the small GitHub Action below, which reads one row every three days so the project stays active. This is a common community workaround, not an official Supabase feature, so still check the dashboard after long breaks.
- **Email:** Supabase's built-in email sender is meant for testing and only sends a limited number of emails. Before opening registration to a whole school, set up your own email sender under **Authentication → Emails → SMTP Settings** (for example Brevo, Resend or a Google Workspace account).

### Optional keep-alive (GitHub Action)

In your GitHub repository, create `.github/workflows/keepalive.yml`:

```yaml
name: Keep Supabase awake
on:
  schedule:
    - cron: '17 1 */3 * *'   # every 3 days
  workflow_dispatch:
jobs:
  ping:
    runs-on: ubuntu-latest
    steps:
      - run: |
          curl -s -o /dev/null -w "%{http_code}\n" \
            "${{ secrets.SUPABASE_URL }}/rest/v1/chapters?select=id&limit=1" \
            -H "apikey: ${{ secrets.SUPABASE_KEY }}"
```

Then add two repository secrets under **Settings → Secrets and variables → Actions**: `SUPABASE_URL` and `SUPABASE_KEY`, with the same values as in `index.html`.

---

## What the database protects (and what it doesn't)

These rules are enforced by Supabase itself, not just hidden in the app:

- **Accounts:** new accounts always start as *Pending*. Nobody can approve themselves, give themselves an officer role or move to another chapter. Only chapter officers approve their chapter, and only the Regional Council assigns regional roles or transfers people.
- **Startups:**
  - New startups start as *Pending*.
  - Only chapter officers can approve a startup or give it awards.
  - Only the founder, managers and officers can edit it.
- **Documents:** private documents and uploaded files can be opened only by the startup's team, its chapter officers and the Regional Council.
- **Traction:** startups submit their numbers, but only officers can mark an update *Verified*.
- **Submissions:** only the entrant can submit requirements, and only the officers who posted the competition can mark them complete.
- **Posts:** members can RSVP or register, but only officers can edit a post.
- **Contact details:** email, phone and student ID number are kept apart, visible only to the person and their chapter officers.

Two things to know:

- **"Hide exact figures"** hides a startup's traction numbers in the app. The numbers themselves stay readable by anyone who queries the database directly, because every visitor's browser needs them to calculate the leaderboard. Ask before putting truly confidential financials in traction updates. Use a private document instead.
- **Profiles** (name, chapter, role, skills, photo) are public so the directory and member counts work.

## Backups

Once a month, use **Admin → Data management → Download backup**, and before any big clean-up. The file restores everything from the same page.

## Starting a new school year

**Admin → School years → Start S.Y. 2027–2028.** You choose whether to:

- ask members to renew (officers approve renewals)
- hand over chapter presidents
- return last year's unverified traction updates
- reset recruitment

Last year stays viewable from the school-year selector in the top bar.
