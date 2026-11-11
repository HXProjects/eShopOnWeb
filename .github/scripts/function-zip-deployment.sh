#!/usr/bin/env bash
set -euo pipefail

mode=${1:?Provide submit or verify}
app=${2:?Provide the Function App name}
state="$RUNNER_TEMP/$app.deployment-url"
message="github-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}-$app"

if [[ "$mode" != submit && "$mode" != verify ]]; then
  echo "::error::Unknown Function deployment operation: $mode"
  exit 1
fi

credentials=$(az webapp deployment list-publishing-credentials \
  --resource-group "$RESOURCE_GROUP" --name "$app" --output json)
username=$(jq -er '.publishingUserName | strings | select(length > 0)' <<< "$credentials")
password=$(jq -er '.publishingPassword | strings | select(length > 0)' <<< "$credentials")
echo "::add-mask::$username"
echo "::add-mask::$password"
scmHost=$(az functionapp show --resource-group "$RESOURCE_GROUP" --name "$app" \
  --query "enabledHostNames[?contains(@, '.scm.')]|[0]" --output tsv)
if [[ -z "$scmHost" || ! "$scmHost" =~ ^[a-zA-Z0-9.-]+$ || "$scmHost" != *".scm."* ]]; then
  echo "::error::No valid SCM hostname was returned for $app."
  exit 1
fi

if [[ "$mode" == submit ]]; then
  archive=${3:?Provide the ZIP archive}
  rm -f "$state"
  headers="$RUNNER_TEMP/$app.deployment-headers"
  status=$(curl --silent --show-error --connect-timeout 30 --max-time 300 \
    --user "$username:$password" --request POST \
    --header "Content-Type: application/zip" --data-binary "@$archive" \
    --dump-header "$headers" --output "$RUNNER_TEMP/$app.deployment-response" \
    --write-out '%{http_code}' "https://$scmHost/api/zipdeploy?isAsync=true&message=$message")
  if [[ "$status" != 202 ]]; then
    echo "::error::ZIP submission for $app returned HTTP $status; acceptance was not confirmed."
    exit 1
  fi
  deploymentUrl=$(awk 'tolower($1) == "location:" {gsub("\r", "", $2); print $2}' "$headers")
  prefix="https://$scmHost/api/deployments/"
  if [[ "$deploymentUrl" != "$prefix"* || "$deploymentUrl" == *$'\n'* ]]; then
    echo "::error::Kudu did not return a valid deployment status URL for $app."
    exit 1
  fi
  printf '%s\n' "$deploymentUrl" > "$state"
  echo "ZIP accepted for $app; correlation message: $message. Completion is checked separately."
else
  deploymentUrl=$(cat "$state")
  prefix="https://$scmHost/api/deployments/"
  if [[ "$deploymentUrl" != "$prefix"* || "$deploymentUrl" == *$'\n'* ]]; then
    echo "::error::Invalid deployment status URL for $app."
    exit 1
  fi
  response="$RUNNER_TEMP/$app.deployment-status.json"
  for ((attempt=1; attempt<=30; attempt++)); do
    status=$(curl --silent --show-error --connect-timeout 10 --max-time 20 \
      --user "$username:$password" --output "$response" --write-out '%{http_code}' \
      "$deploymentUrl")
    case "$status" in
      200)
        if ! jq -e --arg message "$message" '.message == $message' "$response" > /dev/null; then
          echo "::warning::Kudu has not returned the deployment for $message yet (attempt $attempt/30)."
          if (( attempt < 30 )); then sleep 10; fi
          continue
        fi
        deploymentId=$(jq -er '.id | strings | select(test("^[a-zA-Z0-9-]+$"))' "$response")
        deploymentUrl="$prefix$deploymentId"
        jq -e '.status | type == "number"' "$response" > /dev/null
        deploymentStatus=$(jq -r '.status' "$response")
        case "$deploymentStatus" in
          4)
            echo "Deployment $deploymentId succeeded for $app."
            exit 0
            ;;
          3)
            echo "::error::Deployment $deploymentId failed for $app. Inspect its Kudu deployment logs."
            exit 1
            ;;
          0|1|2) echo "$app deployment $deploymentId is pending (status $deploymentStatus)." ;;
          *)
            echo "::error::Unexpected deployment status $deploymentStatus for $app."
            exit 1
            ;;
        esac
        ;;
      404|429|502|503|504)
        echo "::warning::Status check for $app returned HTTP $status (attempt $attempt/30)."
        ;;
      *)
        echo "::error::Status check for $app returned HTTP $status."
        exit 1
        ;;
    esac
    if (( attempt < 30 )); then sleep 10; fi
  done
  echo "::error::Could not confirm deployment $message succeeded for $app within 30 checks."
  exit 1
fi
