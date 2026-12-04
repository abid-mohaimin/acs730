#!/usr/bin/env bash
# boot-to-ready.sh ansible|golden <golden-ami-id>
#
# Task 6: time from launch to the server answering HTTP 200, measured the
# same way for both paths:
#
#   clock start = the instance's EC2 LaunchTime, which AWS stamps when it
#                 accepts the RunInstances call
#   clock stop  = the first HTTP 200 from the instance, polled every second
#
# Using LaunchTime for both means Terraform's own overhead (refresh, and
# terminating the old instance during -replace) is not counted against
# either path. Only names and durations are printed: no instance ids or IPs,
# so the output can go straight into evidence/.
#
# Run from assignment2/:
#   scripts/boot-to-ready.sh ansible 2>&1 | tee evidence/boot-to-ready-ansible.txt
#   scripts/boot-to-ready.sh golden ami-0123456789abcdef0 2>&1 | tee evidence/boot-to-ready-golden.txt
set -euo pipefail

mode=${1:?usage: boot-to-ready.sh ansible|golden [golden-ami-id]}
here=$(cd "$(dirname "$0")/.." && pwd)
tf() { terraform -chdir="$here/terraform" "$@"; }
now() { date -u +%s; }
stamp() { date -u -d "@$1" +%H:%M:%SZ; }
has_golden() { tf state list 2>/dev/null | grep -qx 'aws_instance.golden\[0\]'; }

case "$mode" in
  ansible)
    name=a2-web-1
    label="converge on boot (stock AL2023, then Ansible over SSM)"
    apply_args=(-replace='aws_instance.web[0]')
    url_expr='web_urls'
    ;;
  golden)
    ami=${2:?golden mode needs the AMI id from the Packer build}
    name=a2-golden-1
    label="golden AMI (nginx baked in by Packer, no configuration step)"
    apply_args=(-var "golden_ami_id=$ami")
    # Always time a FRESH launch: if a golden instance already exists,
    # replace it rather than measuring one that booted earlier.
    if has_golden; then apply_args+=(-replace='aws_instance.golden[0]'); fi
    url_expr='golden_url'
    ;;
  *) echo "mode must be ansible or golden" >&2; exit 2 ;;
esac

# If a golden instance already exists, the converge run must carry the AMI
# var or Terraform would destroy it. Only then: passing it when no golden
# instance exists would CREATE one as a side effect of this run.
if [ "$mode" = ansible ] && has_golden && [ -n "${GOLDEN_AMI_ID:-}" ]; then
  apply_args+=(-var "golden_ami_id=$GOLDEN_AMI_ID")
fi

echo "path:  $label"
echo "host:  $name"
echo "clock: EC2 LaunchTime -> first HTTP 200 (polled every 1 s)"
echo

t_apply_start=$(now)
tf apply -input=false -auto-approve "${apply_args[@]}" >/tmp/boot-to-ready-apply.log 2>&1 \
  || { echo "terraform apply failed, see /tmp/boot-to-ready-apply.log" >&2; exit 1; }
t_apply_end=$(now)

if [ "$url_expr" = web_urls ]; then
  url=$(tf output -json web_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')
else
  url=$(tf output -raw golden_url)
fi

# Poll in the background from the moment apply returns, so the stop time is
# the real first 200 and not "whenever the converge happened to finish".
poll_file=$(mktemp)
(
  deadline=$(( $(now) + 900 ))
  until [ "$(curl -s -o /dev/null -m 2 -w '%{http_code}' "$url" || true)" = 200 ]; do
    [ "$(now)" -gt "$deadline" ] && { echo "no HTTP 200 within 15 minutes" >&2; exit 1; }
    sleep 1
  done
  now >"$poll_file"
) &
poller=$!

if [ "$mode" = ansible ]; then
  cd "$here/ansible"
  for i in $(seq 1 60); do
    ansible "$name" -m ansible.builtin.ping >/dev/null 2>&1 && break
    [ "$i" -eq 60 ] && { echo "SSM agent never registered" >&2; kill $poller; exit 1; }
    sleep 2
  done
  t_ssm=$(now)
  ansible-playbook site.yml -l "$name" >/tmp/boot-to-ready-converge.log 2>&1 \
    || { echo "converge failed, see /tmp/boot-to-ready-converge.log" >&2; kill $poller; exit 1; }
  t_converge=$(now)
  recap=$(grep -E "^$name +:" /tmp/boot-to-ready-converge.log | tr -s ' ')
fi

wait $poller
t_200=$(cat "$poll_file"); rm -f "$poll_file"

launch_iso=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=$name" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].LaunchTime' --output text)
t_launch=$(date -u -d "$launch_iso" +%s)

# Refuse to report a number for an instance this run did not launch.
if [ "$t_launch" -lt "$((t_apply_start - 5))" ]; then
  echo "ERROR: $name was launched at $(stamp "$t_launch"), before this run's apply" >&2
  echo "started at $(stamp "$t_apply_start"). Not a fresh launch; no timing reported." >&2
  exit 1
fi

echo "EC2 LaunchTime (clock start)    $(stamp "$t_launch")   +0 s"
echo "terraform apply returned        $(stamp "$t_apply_end")   +$((t_apply_end - t_launch)) s   (apply ran $((t_apply_end - t_apply_start)) s in total)"
if [ "$mode" = ansible ]; then
  echo "SSM ping answered               $(stamp "$t_ssm")   +$((t_ssm - t_launch)) s"
  echo "converge finished               $(stamp "$t_converge")   +$((t_converge - t_launch)) s"
  echo "converge recap                  $recap"
fi
echo "first HTTP 200 (clock stop)     $(stamp "$t_200")   +$((t_200 - t_launch)) s"
echo
echo "boot-to-ready: $((t_200 - t_launch)) seconds"
