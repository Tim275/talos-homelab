#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit
export LC_ALL=C
: "${ACTION:?}"

customer_number='^[a-z]{1,5}[0-9]{2,12}$'
SERVICES=$(printf '%s' "${SERVICES:-}" | tr '[:upper:],' '[:lower:] ' | xargs -n1 | sort -u)
ADDRESS=$(printf '%s' "${ADDRESS:-}" | tr '[:upper:]' '[:lower:]')
EMAIL=$(jq -r '.inputs.email // ""' "$GITHUB_EVENT_PATH")
[ -z "$EMAIL" ] || echo "::add-mask::$EMAIL"
EMAIL=$(printf '%s' "$EMAIL" | tr '[:upper:]' '[:lower:]')
[ -z "$EMAIL" ] || echo "::add-mask::$EMAIL"

KC=${KC:-http://keycloak-service.keycloak.svc.cluster.local:8080}
REALM=customers
domain=$(sed -n 's/^  domain: //p' kubernetes/platform/automation/crossplane/overlays/prod/environment.yaml)

# staging merges itself, so it shows the latest order first
cancelled() {
  f=kubernetes/customers/staging/$1.yaml
  [ -e "$f" ] || f=kubernetes/customers/prod/$1.yaml
  grep -qsx '  suspended: true' "$f"
}
die() { echo "$1" >&2; exit 1; }
report() { echo "$1" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

if [ "$ACTION" != expire ]; then
  CUSTOMER=$(printf '%s' "${CUSTOMER:?}" | tr '[:upper:]' '[:lower:]')
  [[ $CUSTOMER =~ $customer_number ]] || die "customer number invalid"
fi

case $ACTION in
  create)
    [ -n "$EMAIL" ] || { report "no email given, nobody invited"; exit 0; }
    ;;
  invite)
    order=kubernetes/customers/prod/$CUSTOMER.yaml
    [ -e "$order" ] || die "no order for $CUSTOMER in prod"
    ! cancelled "$CUSTOMER" || die "$CUSTOMER is cancelled, resume first"
    ADDRESS=$(sed -n 's/^  address: //p' "$order" | tr -d "\"'")
    SERVICES=$(sed -n '/^  services:/,/^  [a-z]/s/^ *- //p' "$order")
    ;;
  remove-user|cancel|resume|delete|expire) ;;
  *) die "unknown action: $ACTION" ;;
esac

case $ACTION in
  create|invite|remove-user)
    [[ $EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+\.[a-z]{2,}$ ]] || die "email missing or invalid"
    ;;
esac

if [ "$ACTION" = create ] || [ "$ACTION" = invite ]; then
  [[ $ADDRESS =~ ^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$ ]] || die "address invalid"
  [ -n "$SERVICES" ] || die "no services"
  for s in $SERVICES; do
    url=https://$ADDRESS-$s.$domain/healthz
    tries=0
    until curl -sf -o /dev/null --max-time 10 "$url"; do
      tries=$((tries + 1))
      [ $tries -lt 60 ] || die "$url did not answer within 30 minutes, run the workflow again with action invite once the order is live"
      sleep 30
    done
  done
fi

secret=${CLIENT_SECRET:-}
if [ -z "$secret" ]; then
  sa=/var/run/secrets/kubernetes.io/serviceaccount
  secret=$(curl -sSf --cacert $sa/ca.crt -H "Authorization: Bearer $(cat $sa/token)" \
    https://kubernetes.default.svc/api/v1/namespaces/keycloak/secrets/keycloak-customer-invite-client-secret | jq -r '.data.clientSecret // ""' | base64 -d) || die "client secret of customer-invite not readable"
fi
[ -n "$secret" ] || die "client secret of customer-invite not readable"
echo "::add-mask::$secret"
token=$(curl -sSf --max-time 30 -d grant_type=client_credentials -d client_id=customer-invite --data-urlencode "client_secret=$secret" \
  "$KC/realms/$REALM/protocol/openid-connect/token" | jq -r '.access_token // ""') || die "login as customer-invite failed"
[ -n "$token" ] || die "login as customer-invite failed"
echo "::add-mask::$token"

api() {
  method=$1 path=$2
  shift 2
  curl -sSf --max-time 30 -X "$method" -H "Authorization: Bearer $token" -H "Content-Type: application/json" "$KC/admin/realms/$REALM$path" "$@"
}
# fails on anything but a JSON array
list() {
  api GET "$@" | jq -ce arrays
}
members() {
  list "/groups/$1/members?max=1000" | jq -r '.[].id'
}
# true if the user belongs to another customer with a running order
served_elsewhere() {
  names=$(list "/users/$1/groups" | jq -r '.[].name')
  [ -n "$names" ] || die "groups of a user not readable"
  for g in $names; do
    [ "$g" != "$CUSTOMER" ] && [ -e "kubernetes/customers/prod/$g.yaml" ] || continue
    ! cancelled "$g" || continue
    echo true
    return
  done
  echo false
}
has_password() {
  list "/users/$1/credentials" | jq 'any(.[]; .type == "password")'
}
set_enabled() {
  user=$(api GET "/users/$1" | jq -c --argjson e "$2" '.enabled = $e')
  api PUT "/users/$1" -d "$user"
}
leave_group() {
  api DELETE "/users/$1/groups/$gid"
  api POST "/users/$1/logout"
}

if [ "$ACTION" = expire ]; then
  # same 72h as the invitation link
  before=$((($(date +%s) - 259200) * 1000))
  groups=$(list "/groups?max=1000" | jq -r --arg n "$customer_number" '.[] | select(.name | test($n)) | .id')
  expired=0
  for g in $groups; do
    ids=$(list "/groups/$g/members?max=1000" | jq -r --argjson b "$before" '.[] | select((.createdTimestamp // $b) < $b) | .id')
    for id in $ids; do
      accepted=$(has_password "$id")
      [ "$accepted" = false ] || continue
      api DELETE "/users/$id"
      expired=$((expired + 1))
    done
  done
  # no group means no customer: locked in one night, removed in the next
  locked=0 gone=0
  users=$(list "/users?max=10000" | jq -r '.[] | select(.username | startswith("service-account-") | not) | "\(.id) \(.enabled)"')
  while read -r id enabled; do
    [ -n "$id" ] || continue
    n=$(list "/users/$id/groups" | jq length)
    [ "$n" = 0 ] || continue
    if [ "$enabled" = false ]; then
      api DELETE "/users/$id"
      gone=$((gone + 1))
    else
      set_enabled "$id" false
      api POST "/users/$id/logout"
      locked=$((locked + 1))
    fi
  done <<< "$users"
  report "expire: $expired invitations never accepted and $gone locked users without a customer removed, $locked users without a customer locked"
  exit 0
fi

gid=$(list /groups -G --data-urlencode "search=$CUSTOMER" --data-urlencode exact=true | jq -r --arg n "$CUSTOMER" '.[] | select(.name == $n) | .id')
if [ -z "$gid" ]; then
  case $ACTION in
    cancel|resume|delete) report "no group $CUSTOMER, nothing to $ACTION"; exit 0 ;;
    *) die "group $CUSTOMER missing in realm $REALM, is the order synced?" ;;
  esac
fi

case $ACTION in
  cancel|resume|delete)
    enable=true count=0 kept=0
    [ "$ACTION" = resume ] || enable=false
    ids=$(members "$gid")
    for id in $ids; do
      if [ "$enable" = false ]; then
        other=$(served_elsewhere "$id")
        if [ "$other" = true ]; then
          kept=$((kept + 1))
          continue
        fi
      fi
      set_enabled "$id" "$enable"
      [ "$enable" = true ] || api POST "/users/$id/logout"
      count=$((count + 1))
    done
    report "$ACTION: $count users of $CUSTOMER, enabled=$enable, $kept unchanged because of other customers"
    exit 0
    ;;
esac

uid=$(list /users -G --data-urlencode "email=$EMAIL" --data-urlencode exact=true | jq -r '.[0].id // empty')
groups='[]'
[ -z "$uid" ] || groups=$(list "/users/$uid/groups" | jq -c 'map({id, path})')
member=$(jq -n --argjson g "$groups" --arg id "$gid" 'any($g[]; .id == $id)')

if [ "$ACTION" = remove-user ]; then
  [ "$member" = true ] || die "this email is not a user of $CUSTOMER"
  n=$(jq -n --argjson g "$groups" '$g | length')
  if [ "$n" -gt 1 ]; then
    leave_group "$uid"
    other=$(served_elsewhere "$uid")
    [ "$other" = true ] || set_enabled "$uid" false
    report "remove-user: 1 user taken out of $CUSTOMER, account kept for other customers, enabled=$other"
  else
    api DELETE "/users/$uid"
    report "remove-user: 1 user of $CUSTOMER deleted"
  fi
  exit 0
fi

if [ -n "$uid" ]; then
  accepted=$(has_password "$uid")
  if [ "$accepted" = true ]; then
    set_enabled "$uid" true
    if [ "$member" = false ]; then
      api PUT "/users/$uid/groups/$gid"
      report "$ACTION: existing account added to $CUSTOMER, no mail needed"
      exit 0
    fi
    [ "$ACTION" = invite ] || { report "$ACTION: already a user of $CUSTOMER, nothing changed"; exit 0; }
    # lost phone: old code, password and sessions end now, not when the mail is used
    otps=$(list "/users/$uid/credentials" | jq -r '.[] | select(.type == "otp") | .id')
    for id in $otps; do
      api DELETE "/users/$uid/credentials/$id"
    done
    random=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    printf '{"type":"password","temporary":false,"value":"%s"}' "$random" | api PUT "/users/$uid/reset-password" -d @-
    api POST "/users/$uid/logout"
  elif [ "$accepted" = false ]; then
    # a new user id makes older links useless
    api DELETE "/users/$uid"
    uid=
  else
    die "credentials of the user not readable"
  fi
fi
if [ -z "$uid" ]; then
  user=$(jq -cn --arg e "$EMAIL" --arg c "/$CUSTOMER" --argjson g "$groups" '{username: $e, email: $e, enabled: true, groups: ([$g[].path, $c] | unique)}')
  for _ in 1 2 3; do
    ! api POST /users -d "$user" || break
    sleep "${RETRY_WAIT:-5}"
  done
  uid=$(list /users -G --data-urlencode "email=$EMAIL" --data-urlencode exact=true | jq -r '.[0].id // empty') || uid=
  [ -n "$uid" ] || die "user not created, run invite again for: $(jq -r --arg c "$CUSTOMER" '[$c, .[].path[1:]] | unique | join(" ")' <<< "$groups")"
fi
service=$(printf '%s\n' "$SERVICES" | sed -n 1p)
redirect=$(jq -rn --arg u "https://$ADDRESS-$service.$domain/" '$u | @uri')
api PUT "/users/$uid/execute-actions-email?client_id=$service-$CUSTOMER&redirect_uri=$redirect" -d '["VERIFY_EMAIL","UPDATE_PASSWORD","CONFIGURE_TOTP"]'
report "$ACTION: invitation for $CUSTOMER handed to the mail provider, valid for 72 hours"
