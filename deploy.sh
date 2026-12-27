#!/usr/bin/env bash
# Put one of ThinkCloud's apps on a small Google Cloud server, in your own
# Google account, from Cloud Shell.
#
#   1. Open https://shell.cloud.google.com/?show=terminal signed in with the
#      Google account that should own (and pay for) the server.
#   2. Paste ONE of:
#        bash <(curl -fsSL https://raw.githubusercontent.com/wannaco/cloudshell-deploy/main/deploy.sh) chatlite
#        bash <(curl -fsSL https://raw.githubusercontent.com/wannaco/cloudshell-deploy/main/deploy.sh) chatkit
#        bash <(curl -fsSL https://raw.githubusercontent.com/wannaco/cloudshell-deploy/main/deploy.sh) gws-manager
#        bash <(curl -fsSL https://raw.githubusercontent.com/wannaco/cloudshell-deploy/main/deploy.sh) shared-mailbox
#
# What it does, all inside your own Google Cloud account:
#   - checks you have a billing account first (Google requires one, with a card,
#     even for the free tier) and waits while you create one if you don't
#   - creates a project for the app, or reuses the one from an earlier run
#   - offers a budget alert, so Google emails you before a bill can grow
#   - creates one e2-micro server (US region, 30 GB standard disk: the free-tier
#     shape) with no Google Cloud permissions of its own, and opens ports 80/443
#   - the server installs Docker and the app, and gets an HTTPS certificate for
#     your address (your own subdomain, or a temporary <ip>.sslip.io address)
#   - prints the address, the login, the monthly cost and how to delete it all
#
# Safe to re-run: it reuses the project, firewall rule, budget and server.
# Read README.md for the costs and the warnings before you run it.
set -euo pipefail

APP_REF="${APP_REF:-main}"   # branch/tag of the app's own repo to install from

say()  { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }
ask()  { local a=""; read -r -p "$1" a </dev/tty || true; printf '%s' "${a:-${2:-}}"; }
confirm() { case "$(ask "$1 [Y/n]: " y)" in [nN]*) return 1 ;; *) return 0 ;; esac; }

command -v gcloud >/dev/null || die "Run this in Google Cloud Shell: https://shell.cloud.google.com/?show=terminal"

# ── 0. Which app ──────────────────────────────────────────────────────────
APP="${1:-}"
if [ -z "$APP" ]; then
  echo "Which app should go on the server?"
  echo "  1) ChatLite        website chat"
  echo "  2) ChatKit         chatbot builder for Chatwoot (needs a Chatwoot you already run)"
  echo "  3) GWS Manager     Google Workspace security and admin"
  echo "  4) Shared Mailbox  shared team inbox for Google Workspace"
  case "$(ask 'Choice: ')" in
    1) APP=chatlite ;; 2) APP=chatkit ;; 3) APP=gws-manager ;; 4) APP=shared-mailbox ;;
    *) die "Pick 1, 2, 3 or 4." ;;
  esac
fi
case "$APP" in
  chatlite)       NAME="ChatLite";       SUB="chat";    REPO="wannaco/chatlite" ;;
  chatkit)        NAME="ChatKit";        SUB="bots";    REPO="wannaco/chatkit" ;;
  gws-manager)    NAME="GWS Manager";    SUB="admin";   REPO="wannaco/gws-manager" ;;
  shared-mailbox) NAME="Shared Mailbox"; SUB="mailbox"; REPO="wannaco/gw-mailbox" ;;
  *) die "Unknown app '$APP'. Use chatlite, chatkit, gws-manager or shared-mailbox." ;;
esac
VM="$APP"
TAG="$APP-web"

EMAIL=""
ACCOUNT="$(gcloud config get-value account 2>/dev/null || true)"
[ -n "$ACCOUNT" ] || die "Cloud Shell isn't signed in. Run: gcloud auth login"

cat <<EOF

────────────────────────────────────────────────────────────────────────
  $NAME on a small Google Cloud server, signed in as $ACCOUNT

  What it costs (Google bills you directly, ThinkCloud never sees it):
   - The server and its disk are inside Google's free tier: one e2-micro
     server per billing account, in a US region.
   - Its public internet address is NOT free: about US\$3.65 a month.
   - Data sent out above 1 GB a month is billed (a small business rarely
     gets near that).
   - A second server on the same billing account is not free: about
     US\$7-8 a month more.

  Code: https://github.com/wannaco/cloudshell-deploy (this script)
        https://github.com/$REPO (the app)
────────────────────────────────────────────────────────────────────────
EOF
confirm "Continue?" || exit 0

# ── 1. Billing, before anything is created ───────────────────────────────
list_billing() { gcloud billing accounts list --filter='open=true' --format='value(name,displayName)' 2>/dev/null || true; }
mapfile -t ACCTS < <(list_billing)
while [ "${#ACCTS[@]}" -eq 0 ]; do
  cat <<EOF

This Google account has no billing account yet. Google asks for one, with a
card, before it will create any server, even a free one.

  1. Open https://console.cloud.google.com/billing/create in a new tab.
  2. Fill in the name, address and card, and finish.
  3. If Google starts you on a free trial, also click "Activate full account"
     (Billing → Overview). A trial account is closed after 90 days and its
     server is stopped and then deleted. Activating doesn't charge anything
     by itself.

Nothing has been created yet.
EOF
  [ "$(ask 'Press Enter once it is created (or type q to stop): ')" = "q" ] && exit 0
  mapfile -t ACCTS < <(list_billing)
  [ "${#ACCTS[@]}" -eq 0 ] && warn "Still no billing account. A new one can take a minute to show up."
done
if [ "${#ACCTS[@]}" -eq 1 ]; then
  BA="$(printf '%s' "${ACCTS[0]}" | cut -f1)"
else
  echo "Which billing account should pay for the server?"
  for i in "${!ACCTS[@]}"; do printf '  %d) %s\n' "$((i+1))" "$(printf '%s' "${ACCTS[$i]}" | tr '\t' ' ')"; done
  N="$(ask 'Choice [1]: ' 1)"
  [[ "$N" =~ ^[0-9]+$ ]] && [ "$N" -ge 1 ] && [ "$N" -le "${#ACCTS[@]}" ] || die "Not a valid choice."
  BA="$(printf '%s' "${ACCTS[$((N-1))]}" | cut -f1)"
fi
BA="${BA##*/}"
CURRENCY="$(gcloud billing accounts describe "$BA" --format='value(currencyCode)' 2>/dev/null || true)"
say "Billing account $BA${CURRENCY:+ ($CURRENCY)}"
warn "If this billing account is on a free trial, activate it as a full account
before the 90 days end (Billing → Overview → Activate), or Google stops and
then deletes the server."

# ── 2. Project ────────────────────────────────────────────────────────────
mapfile -t PREV < <(gcloud projects list \
  --filter="lifecycleState=ACTIVE AND (labels.thinkcloud-app=$APP OR projectId:$APP-*)" \
  --format='value(projectId)' 2>/dev/null || true)
PROJECT=""
if [ "${#PREV[@]}" -gt 0 ]; then
  echo "Found a project from an earlier run: ${PREV[0]}"
  confirm "Use it?" && PROJECT="${PREV[0]}"
fi
if [ -z "$PROJECT" ]; then
  PROJECT="$APP-$(od -An -N3 -tx1 /dev/urandom | tr -d " \n")"
  say "Creating project $PROJECT…"
  gcloud projects create "$PROJECT" --name="$NAME" \
    --labels="thinkcloud-app=$APP" 2>/tmp/tc-proj-err || {
      cat /tmp/tc-proj-err >&2
      die "Couldn't create the project. If you've never opened Google Cloud with this
account, open https://console.cloud.google.com once, accept the terms, and run this again."; }
fi
gcloud config set project "$PROJECT" >/dev/null 2>&1
G=(--project "$PROJECT" --quiet)

if [ "$(gcloud billing projects describe "$PROJECT" --format='value(billingEnabled)' 2>/dev/null)" != "True" ]; then
  say "Linking billing account $BA to $PROJECT…"
  gcloud billing projects link "$PROJECT" --billing-account="$BA" >/dev/null
fi

# ── 3. Is another e2-micro already using the free hours? ─────────────────
say "Checking for other small servers on this billing account…"
OTHERS=""
while read -r p; do
  [ -n "$p" ] || continue
  gcloud services list --enabled --project "$p" --filter='config.name=compute.googleapis.com' \
    --format='value(config.name)' 2>/dev/null | grep -q . || continue
  while read -r n z; do
    [ -n "$n" ] || continue
    [ "$p" = "$PROJECT" ] && [ "$n" = "$VM" ] && continue
    OTHERS+="    $p: $n ($z)"$'\n'
  done < <(gcloud compute instances list --project "$p" --filter='machineType~e2-micro' \
             --format='value(name,zone.basename())' 2>/dev/null || true)
done < <(gcloud billing projects list --billing-account="$BA" --format='value(projectId)' 2>/dev/null || true)
if [ -n "$OTHERS" ]; then
  warn "This billing account already runs these e2-micro servers:"
  printf '%s' "$OTHERS"
  warn "The free tier covers one server's hours a month in total, so this new one
would cost about US\$7-8 a month on top of its address."
  confirm "Create it anyway?" || exit 0
fi

# ── 4. Compute Engine, region, admin, address ────────────────────────────
say "Turning on Compute Engine (can take a minute)…"
gcloud services enable compute.googleapis.com "${G[@]}"

# ── 5. Budget alert ───────────────────────────────────────────────────────
# Done after Compute Engine: a brand-new project can refuse this call for a
# minute or two while Google applies the owner's permissions.
BUDGET_NAME="$NAME server ($PROJECT)"
gcloud services enable billingbudgets.googleapis.com "${G[@]}" >/dev/null 2>&1 || true
if gcloud billing budgets list --billing-account="$BA" --billing-project="$PROJECT" \
     --format='value(displayName)' 2>/dev/null | grep -qxF "$BUDGET_NAME"; then
  echo "Budget alert already set: $BUDGET_NAME"
else
  echo
  echo "A budget alert emails the billing account's admins when this project's"
  echo "spending reaches 50% and 100% of an amount you choose. It does NOT stop"
  echo "the server or cap the bill; it tells you early."
  if confirm "Create a budget alert?"; then
    AMT="$(ask "Monthly amount in ${CURRENCY:-your billing currency} [5]: " 5)"
    [[ "$AMT" =~ ^[0-9]+([.][0-9]+)?$ ]] || die "Not a number: $AMT"
    bok=""
    for try in 1 2 3 4 5 6 7 8; do
      if gcloud billing budgets create --billing-account="$BA" --billing-project="$PROJECT" \
           --display-name="$BUDGET_NAME" --budget-amount="${AMT}${CURRENCY}" \
           --filter-projects="projects/$PROJECT" \
           --threshold-rule=percent=0.5 --threshold-rule=percent=1.0 >/dev/null 2>/tmp/tc-budget-err; then
        bok=1; break
      fi
      # Only wait out the new-project delay; any other error won't fix itself.
      grep -qE 'USER_PROJECT_DENIED|SERVICE_DISABLED|has not been used in project' /tmp/tc-budget-err || break
      [ "$try" -eq 1 ] && printf 'Waiting for Google to finish setting up the new project'
      printf '.'; sleep 20
    done
    echo
    if [ -n "$bok" ]; then
      say "Budget alert set at $AMT ${CURRENCY}."
    else
      BERR="$(grep -m1 '^ERROR' /tmp/tc-budget-err || tail -n1 /tmp/tc-budget-err || true)"
      warn "Couldn't create the budget alert: ${BERR:0:200}"
      warn "Creating budgets needs the Billing Account Administrator or Billing Account
Costs Manager role on this billing account. Nothing else is affected; the setup
carries on. Set one by hand later: https://console.cloud.google.com/billing/$BA/budgets"
    fi
  fi
fi

ZONE="$( (gcloud compute instances list "${G[@]}" --filter="name=$VM" --format='value(zone.basename())' 2>/dev/null || true) | head -n1)"
if [ -n "$ZONE" ]; then
  say "Server $VM already exists in $ZONE: reusing it."
else
  echo "Region (the free tier only covers these three):"
  echo "  1) us-central1 (Iowa)   2) us-east1 (South Carolina)   3) us-west1 (Oregon)"
  case "$(ask 'Choice [1]: ' 1)" in
    2) ZONE=us-east1-b ;; 3) ZONE=us-west1-b ;; *) ZONE=us-central1-a ;;
  esac
  EMAIL="$(ask "Admin email for logging in to $NAME [$ACCOUNT]: " "$ACCOUNT")"
fi

echo "Which address should $NAME use?"
echo "  1) My own subdomain, e.g. $SUB.mybusiness.com (you'll add one DNS record)"
echo "  2) No domain yet: use a temporary <ip>.sslip.io address"
DMODE="$(ask 'Choice [1]: ' 1)"
DOMAIN=""
if [ "$DMODE" != "2" ]; then
  DOMAIN="$(ask "Subdomain (e.g. $SUB.mybusiness.com): ")"
  DOMAIN="$(printf '%s' "$DOMAIN" | sed -E 's#^https?://##; s#/.*$##' | tr -d ' ' | tr 'A-Z' 'a-z')"
  case "$DOMAIN" in *.*) ;; *) die "That doesn't look like a domain." ;; esac
fi

# ── 6. Network, firewall, server ──────────────────────────────────────────
if ! gcloud compute networks describe default "${G[@]}" >/dev/null 2>&1; then
  say "Creating the default network…"
  gcloud compute networks create default --subnet-mode=auto "${G[@]}"
fi
if ! gcloud compute firewall-rules describe "$TAG" "${G[@]}" >/dev/null 2>&1; then
  say "Opening ports 80 and 443 for the server…"
  gcloud compute firewall-rules create "$TAG" --network=default \
    --allow=tcp:80,tcp:443 --target-tags="$TAG" --source-ranges=0.0.0.0/0 "${G[@]}" \
    --format=none --verbosity=error
fi

STARTUP="$(mktemp)"
trap 'rm -f "$STARTUP" /tmp/tc-proj-err /tmp/tc-budget-err' EXIT
# Runs on the server at boot. Everything it needs comes from the server's
# metadata, so nothing from this Cloud Shell session is baked into it.
cat > "$STARTUP" <<'EOS'
#!/bin/bash
# First-boot setup written by wannaco/cloudshell-deploy. Log: /var/log/thinkcloud-setup.log
set -euo pipefail
exec >>/var/log/thinkcloud-setup.log 2>&1
md() { curl -fsS -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/attributes/$1" 2>/dev/null || true; }
APP="$(md tc-app)"; REF="$(md tc-ref)"; DIR="/opt/$APP"
[ -f "$DIR/.setup-done" ] && exit 0   # later boots: Docker restarts the app itself

# 1 GB swap: the e2-micro has 1 GB of memory
if [ ! -f /swapfile ]; then
  fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh

mkdir -p "$DIR" && cd "$DIR"
EMAIL="$(md tc-admin-email)"; PASS=""
if [ ! -f .env ]; then PASS="$(md tc-admin-password)"; [ -n "$PASS" ] || { echo "no admin password in metadata"; exit 1; }; fi
key() { openssl rand -hex "$1"; }
get() { mkdir -p "$(dirname "$3")"; curl -fsSL "https://raw.githubusercontent.com/$1/$REF/$2" -o "$3"; }
env_once() { [ -f .env ] || ( umask 077; cat > .env ); }

# Wait until Cloud Shell sends the address (after DNS is in place)
DOMAIN=""
until [ -n "$DOMAIN" ]; do DOMAIN="$(md tc-domain)"; [ -n "$DOMAIN" ] || sleep 10; done

case "$APP" in
  chatlite)
    env_once <<EOF
CHATLITE_ADMIN_EMAIL=$EMAIL
CHATLITE_ADMIN_PASSWORD=$PASS
CHATLITE_PORT=8090
EOF
    curl -fsSL "https://raw.githubusercontent.com/wannaco/chatlite/$REF/install.sh" | CHATLITE_DIR="$DIR" bash
    curl -fsSL "https://raw.githubusercontent.com/wannaco/chatlite/$REF/setup-https.sh" | \
      CHATLITE_DIR="$DIR" CHATLITE_DOMAIN="$DOMAIN" CHATLITE_ACME_EMAIL="$EMAIL" CHATLITE_TLS_MODE=letsencrypt bash
    ;;
  chatkit)
    get wannaco/chatkit deploy/docker-compose.yml docker-compose.yml
    get wannaco/chatkit deploy/Caddyfile Caddyfile
    env_once <<EOF
DOMAIN=$DOMAIN
PB_ADMIN_EMAIL=$EMAIL
PB_ADMIN_PASSWORD=$PASS
ENCRYPTION_KEY=$(key 32)
WEBHOOK_SECRET=$(key 24)
EOF
    docker compose up -d
    ;;
  gws-manager)
    get wannaco/gws-manager docker-compose.yml docker-compose.yml
    get wannaco/gws-manager caddy/Caddyfile caddy/Caddyfile
    mkdir -p data
    env_once <<EOF
GWS_DOMAIN=$DOMAIN
ENCRYPTION_KEY=$(key 32)
GWS_ADMIN_EMAIL=$EMAIL
GWS_ADMIN_PASSWORD=$PASS
EOF
    docker compose up -d
    ;;
  shared-mailbox)
    get wannaco/gw-mailbox docker-compose.yml docker-compose.yml
    get wannaco/gw-mailbox Caddyfile Caddyfile
    env_once <<EOF
DOMAIN=$DOMAIN
MAILBOX_PUBLIC_URL=https://$DOMAIN
MAILBOX_ADMIN_EMAIL=$EMAIL
MAILBOX_ADMIN_PASSWORD=$PASS
PB_ENCRYPTION_KEY=$(key 16)
MAILBOX_POLL_SYNC=1
MAILBOX_TIMEZONE=UTC
EOF
    docker compose up -d
    ;;
  *) echo "unknown app $APP"; exit 1 ;;
esac
touch .setup-done
echo "setup done"
EOS

PASS=""
if gcloud compute instances describe "$VM" --zone "$ZONE" "${G[@]}" >/dev/null 2>&1; then
  : # reusing; the password was shown on the first run
else
  PASS="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)"
  say "Creating the e2-micro server in $ZONE…"
  gcloud compute instances create "$VM" --zone "$ZONE" "${G[@]}" \
    --machine-type=e2-micro \
    --image-family=debian-12 --image-project=debian-cloud \
    --boot-disk-size=30GB --boot-disk-type=pd-standard \
    --no-service-account --no-scopes \
    --shielded-secure-boot \
    --tags="$TAG" \
    --labels="thinkcloud-app=$APP" \
    --metadata="tc-app=${APP},tc-ref=${APP_REF},tc-admin-email=${EMAIL},tc-admin-password=${PASS}" \
    --metadata-from-file=startup-script="$STARTUP" \
    --format=none --verbosity=error
fi

IP="$(gcloud compute instances describe "$VM" --zone "$ZONE" "${G[@]}" \
      --format='get(networkInterfaces[0].accessConfigs[0].natIP)')"
[ -n "$IP" ] || die "The server has no public address. Is it stopped? Start it in the console and re-run."
say "The server's address is $IP"

# ── 7. DNS ────────────────────────────────────────────────────────────────
if [ -z "$DOMAIN" ]; then
  DOMAIN="${IP//./-}.sslip.io"
  echo "Using the temporary address $DOMAIN"
else
  cat <<EOF

Add this record where your domain's DNS is managed (GoDaddy, Namecheap, Cloudflare…):

    Type: A     Name: ${DOMAIN%%.*}     Value: $IP
    (on Cloudflare, set it to "DNS only", the grey cloud)

Waiting for the record to show up (usually a few minutes; Ctrl+C to stop and
re-run the script later to carry on)…
EOF
  until curl -fsS "https://dns.google/resolve?name=${DOMAIN}&type=A" 2>/dev/null | grep -q "\"data\":\"$IP\""; do
    printf '.'; sleep 15
  done
  echo; say "DNS is in place."
fi
gcloud compute instances add-metadata "$VM" --zone "$ZONE" "${G[@]}" --metadata="tc-domain=${DOMAIN}" >/dev/null

# ── 8. Wait for HTTPS ─────────────────────────────────────────────────────
say "Installing $NAME and getting the HTTPS certificate (5-10 minutes on a small server)…"
ok=""
for _ in $(seq 1 90); do
  code="$(curl -sS -o /dev/null -m 8 -w '%{http_code}' "https://${DOMAIN}/" 2>/dev/null || true)"
  case "$code" in 2??|3??|401|403|404) ok=1; break ;; esac
  printf '.'; sleep 10
done
echo
if [ -z "$ok" ]; then
  warn "$NAME isn't answering on https://${DOMAIN} yet. See the server's setup log with:
  gcloud compute ssh $VM --zone $ZONE --project $PROJECT --command 'sudo tail -50 /var/log/thinkcloud-setup.log'
Re-running this script is safe."
  exit 1
fi

# The password is on the server now; don't leave it in the server's metadata.
gcloud compute instances remove-metadata "$VM" --zone "$ZONE" "${G[@]}" --keys=tc-admin-password >/dev/null 2>&1 || true

case "$APP" in
  chatlite) OPEN="https://${DOMAIN}/inbox/"
    NEXT="Put the chat on your website, one line before </body>:
    <script src=\"https://${DOMAIN}/widget.js\" data-site=\"SITE_KEY\" defer></script>
  (log in, open the settings to add your site, and use its key as SITE_KEY)" ;;
  chatkit) OPEN="https://${DOMAIN}/"
    NEXT="Log in, open Settings and enter your Chatwoot address, account ID and an
  administrator's access token. Then build a menu and assign the bot to an inbox." ;;
  gws-manager) OPEN="https://${DOMAIN}/"
    NEXT="Create the app's first account on the login page (sign-up closes after it).
  Then connect your Google Workspace: run the Google setup from
  https://github.com/wannaco/gws-manager#readme (a Workspace super admin authorises it)." ;;
  shared-mailbox) OPEN="https://${DOMAIN}/"
    NEXT="The login below is the admin dashboard at https://${DOMAIN}/_/ .
  Connect your Google Workspace and add inboxes: see
  https://github.com/wannaco/gw-mailbox#readme (a Workspace super admin authorises it)." ;;
esac

cat <<EOF

────────────────────────────────────────────────────────────────────────
  $NAME is up.

  Open          $OPEN
  Login         ${EMAIL:-"(set on the first run)"}
  Password      ${PASS:-"(set on the first run; on the server in /opt/$APP/.env)"}
  Save the password now: it isn't shown again.

  Next: $NEXT

  Server: project $PROJECT, $VM in $ZONE, address $IP
  Keep the server running: stopping it can change its address and break
  your DNS record. Updates and backups are not automatic.

  Cost: about US\$3.65 a month for the address, plus data over 1 GB/month.
  Bills: https://console.cloud.google.com/billing/$BA

  To delete everything and stop all charges:
    gcloud projects delete $PROJECT
────────────────────────────────────────────────────────────────────────
EOF
