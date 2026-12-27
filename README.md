# Cloud Shell deploy for ThinkCloud apps

One script that puts one of our apps on a small Google Cloud server **in your own
Google account**. You own the server and Google bills you directly. ThinkCloud
never gets access to the account or the bill.

| App | What it is | Command argument |
|---|---|---|
| [ChatLite](https://github.com/wannaco/chatlite) | Website chat with an agent inbox | `chatlite` |
| [ChatKit](https://github.com/wannaco/chatkit) | Chatbot builder for a Chatwoot you already run | `chatkit` |
| [GWS Manager](https://github.com/wannaco/gws-manager) | Google Workspace security and admin | `gws-manager` |
| [Shared Mailbox](https://github.com/wannaco/gw-mailbox) | Shared team inbox for Google Workspace | `shared-mailbox` |

## Run it

1. Open [Cloud Shell](https://shell.cloud.google.com/?show=terminal), signed in
   with the Google account that should own and pay for the server.
2. Paste the line for your app:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/wannaco/cloudshell-deploy/main/deploy.sh) chatlite
```

Swap `chatlite` for `chatkit`, `gws-manager` or `shared-mailbox`. Without an
argument it asks which app.

It takes about 15 minutes, most of it waiting for the server to install. It's
safe to run again: it reuses the project, firewall rule, budget alert and server
from an earlier run.

## What it costs

| Item | Cost |
|---|---|
| The e2-micro server and its 30 GB standard disk, in `us-central1`, `us-east1` or `us-west1` | Free under [Google's free tier](https://docs.cloud.google.com/free/docs/free-cloud-features) |
| The server's public internet address | About **US$3.65 a month** ([$0.005 an hour](https://cloud.google.com/vpc/network-pricing#ipaddress)). Not covered by the free tier. |
| Data sent out above 1 GB a month (to China and Australia: from the first GB) | Billed per GB. A small business rarely gets near it. |
| A second server on the same billing account | About US$7–8 a month. The free tier covers one server's hours per billing account per month, in total. |

Google may change these terms. Your billing page is the final word.

## Warnings

- **A billing account with a card is required**, even for the free tier. If the
  account has none, the script stops before creating anything, shows the link,
  and waits while you create one.
- **Free trial accounts are closed after 90 days.** If Google started you on a
  trial, click **Activate full account** (Billing → Overview) before it ends, or
  Google stops the server and deletes it after a 30-day grace period. Activating
  doesn't charge anything by itself.
- **Keep the server running.** Stopping it can give it a new address, which
  breaks your DNS record.
- **Updates and backups are not automatic.** The script doesn't set up snapshots
  (they aren't free). Ask us, or see each app's README.
- **1 GB of memory.** The script adds 1 GB of swap. Fine for a small team; a
  busy site needs a bigger (paid) server.

## Keeping the bill where you expect it

- The script **only creates the free-tier shape**: e2-micro, standard disk,
  30 GB, one of the three free US regions, no reserved static address.
- It **checks your billing account for other e2-micro servers** and asks before
  creating one that would be billed.
- It **offers a budget alert** (default 5 in your billing currency). Google
  emails the billing admins at 50% and 100%. A budget alert warns you; it does
  not stop the server or cap the bill.
- **To stop all charges**, delete the project. The script prints the exact
  command at the end, for example:

  ```bash
  gcloud projects delete chatlite-1a2b3c
  ```

## What the script does

1. **Billing first:** finds your billing account, or waits while you create one.
   Nothing is created before this step passes.
2. **Project:** reuses the project from an earlier run (labelled
   `thinkcloud-app=<app>`) or creates `<app>-xxxxxx`, and links billing to it.
3. **Free-hours check** and the **budget alert** described above.
4. **Server:** turns on Compute Engine, opens ports 80 and 443 for this server
   only, and creates the e2-micro running Debian 12, with **no Google Cloud
   service account** (the server can't touch anything else in your account) and
   Secure Boot on.
5. **On the server, at first boot:** adds swap, installs Docker, downloads the
   app's own published install files from its repo, generates its encryption keys
   locally, starts it, and gets an HTTPS certificate from Let's Encrypt. Log:
   `/var/log/thinkcloud-setup.log`.
6. **Address:** your own subdomain (it shows the DNS record to add and waits for
   it) or a temporary `<ip>.sslip.io` address.
7. **Finish:** prints the address, the admin login and the next steps, then
   removes the generated password from the server's metadata. The password only
   lives in `/opt/<app>/.env` on the server after that.

The app images come from the GitHub Container Registry (`ghcr.io/wannaco/…`),
built from each app's public repo.

## After it's up

- **ChatLite:** log in at `/inbox/`, add your site, paste the widget line into
  your website.
- **ChatKit:** log in, enter your Chatwoot address, account ID and an admin
  access token under Settings.
- **GWS Manager** and **Shared Mailbox:** a Google Workspace super admin
  authorises the app's Google access. See each app's README.

## Rather not do this yourself?

We set it up with you, in your account and your name, for a fixed price. The first conversation is free:
[thinkcloud.dev](https://thinkcloud.dev/).
