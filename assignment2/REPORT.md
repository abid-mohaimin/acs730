# Assignment 2: Ansible Role, Pipeline Converge and Golden AMI

Md Abid Al Mohaimin (maamohaimin), ACS730, Seneca Polytechnic

## 1. Introduction

In this assignment I configured a web server in two different ways and compared them with my own numbers. Terraform creates two Amazon Linux 2023 instances. An Ansible role installs and configures nginx on them. The role runs from GitHub Actions as the step right after `terraform apply`. I then baked the same role into a golden AMI with Packer, launched one instance from each path, and timed how long each took to serve its first page.

Everything ran in the AWS Academy Learner Lab. This shaped the design in three ways. The credentials only last for one lab session of about four hours. Every IAM write is denied, so I could only use the ready-made `LabInstanceProfile`. The term budget is fixed, so cleanup is part of the work and not an afterthought.

I chose nginx as the web server instead of the Python `http.server` I used in Lab 6. nginx is a real package that has to be downloaded and configured. That makes the gap between the two approaches easier to see. It also gave the role a proper configuration file to template.

All code is in `assignment2/`, and the workflow is `.github/workflows/assignment2-deploy.yml`. Evidence files are in `assignment2/evidence/`.

## 2. Dynamic inventory (Task 1)

The inventory is `ansible/inventory/a2.aws_ec2.yml`. It uses the `amazon.aws.aws_ec2` plugin, which asks EC2 for the host list at the start of every run. There is no host list for the servers anywhere in the repository. `ansible.cfg` enables only this plugin, so a static hosts file could not be used by mistake. The only inventory-style file is `roles/webserver/tests/inventory`, which `ansible-galaxy init` generates. It holds just `localhost`, for a syntax check of the role on its own, and never points at a server.

The plugin filters on the tag `Assignment=a2` and on the state `running`. The running filter matters because a terminated instance stays visible in the API for a while. Without it, Ansible would try to connect to something that no longer exists. The `Role` tag becomes a group through `keyed_groups`, so every instance tagged `Role=web` lands in `role_web`. The playbook targets that group.

I decided on the tags in Phase 1 and did not change them afterwards. The tags are the contract between Terraform and Ansible. If Terraform changed a tag, the inventory would quietly return nothing.

One design choice kept instance IDs out of the evidence. Lab 6 named each host by its instance ID, so every log line had an `i-0...` string in it. This time the host name comes from the `Name` tag (`a2-web-1`, `a2-web-2`). The plugin documentation explains that `hostnames` sets the inventory host name and that `compose` can set `ansible_host` separately (Ansible Project, n.d.-a). I used `compose` to pass the instance ID to the SSM connection only. The connection plugin reads it from `ansible_aws_ssm_instance_id` (Ansible Project, n.d.-b), so it never shows up in the output.

The connection settings live in `inventory/group_vars/all.yml`, next to the inventory. I put them there and not next to the playbook so that ad-hoc commands, like the ping that waits for the SSM agent, also use SSM.

`evidence/inventory-graph.txt` shows both servers under `@aws_ec2` and `@role_web`. It was captured while the instances were running.

## 3. Role structure (Task 2)

I created the role with `ansible-galaxy init` and kept the generated layout. `evidence/role-tree.txt` shows 8 directories and 11 files: `defaults/`, `vars/`, `tasks/`, `handlers/`, `templates/`, `files/`, `meta/`, `tests/` and the README.

The tasks file has six tasks. The first two install nginx and create the document root. The next two render `nginx.conf` and the landing page from templates. The last two copy a static `robots.txt` from `files/` and make sure nginx is enabled and running. Every module uses its full name, such as `ansible.builtin.template`, and every argument is written as YAML.

I split the variables on purpose. `defaults/main.yml` holds values a user is expected to change, such as the port, the document root, the worker connection limit, the page title and the build tag. Defaults have the lowest precedence, so Packer can override the build tag without touching the role. `vars/main.yml` holds fixed facts about nginx on Amazon Linux, such as the config path and the nginx user. These sit at a higher precedence because nobody should need to change them.

Both templates take their values from these variables. `nginx.conf.j2` renders the port, server name, document root, worker connections, run user and the path to the MIME types file. `index.html.j2` renders the title, the host name, the build tag, the port, the root, the platform and the owner. The page shows the host's `Name` tag, not its IP address. `evidence/template-rendered.txt` shows both rendered files, read back off each host after a converge.

The nginx template task uses `validate: /usr/sbin/nginx -t -c %s`. Ansible tests the new file before it replaces the live one, so a bad value in `defaults/` cannot take the site down. `ansible-lint` also asked me to prefix every role variable with the role name, so they are all named `webserver_...`. The role passes `ansible-lint` at its strictest `production` profile, and the pipeline checks this on every pull request.

## 4. Idempotency (Task 3)

I wrote every task to describe an end state, not an action. `dnf` uses `state: present`. The service uses `state: started`, never `restarted`. A task that restarts on every run can never report zero changes. The only reload happens in a handler, and the handler only runs when the nginx config file actually changed.

I ran the playbook twice from the workstation, back to back, in one command. The second run could not start if the first one failed, and nothing was edited in between.

| Run | a2-web-1 | a2-web-2 |
|---|---|---|
| 1 (`idempotency-run1.txt`) | ok=8 changed=7 failed=0 | ok=8 changed=7 failed=0 |
| 2 (`idempotency-run2.txt`) | ok=7 changed=0 failed=0 | ok=7 changed=0 failed=0 |

In run 1 every task did real work, and the reload handler ran once at the end. In run 2 every task found the host already correct. The handler did not run at all, which is why `ok` dropped from 8 to 7. This shows the role is safe to run on a fresh server and on a configured one with the same command. That is exactly what a pipeline needs, because it runs on every merge.

One small note on `template-rendered.txt`. Each host line there says `CHANGED`. That comes from the `command` module, which always reports a change because it cannot know what a command did. The command only ran `cat`, so nothing on the hosts was changed.

## 5. Pipeline integration and connection method (Task 4)

### 5.1 Connection method: Option A, Ansible over SSM

I chose Option A. The GitHub runner reaches the instances through AWS Systems Manager with the `community.aws.aws_ssm` connection plugin. File transfer goes through my existing state bucket, `acs730-tfstate-072374718788`.

My main reason is that Option A needs nothing inbound. The SSM agent on each instance makes an outbound HTTPS connection, using the permissions in `LabInstanceProfile`. The security group allows port 80 and nothing else. There is no key pair, and no private key exists anywhere, not even for one run. The runner uses the same session credentials that Terraform already uses, so there is no second secret to manage.

Option B would also have worked, but it has an extra problem. A GitHub-hosted runner gets a different public IP address every time. With Option B, port 22 would have to be opened to the runner for each run and closed again afterwards. Otherwise I would have to open it to a very wide range. That adds two more steps that can fail, and a failed cleanup would leave the port open. Option A avoids the whole question.

Option A does have costs. The runner needs the Session Manager plugin, which pip does not install, so the workflow installs it from the `.deb` package. Every task also goes through SSM and S3, which is slower than plain SSH. The converge step took 1 minute 25 seconds for two hosts. I accepted that for the security benefit. Lab 6 also taught me one trap here: the S3 bucket and the SSM region must be the same, or the first task fails.

### 5.2 The workflow

The workflow runs only for changes under `assignment2/`. Changes to `evidence/` and `REPORT.md` are excluded, so committing evidence after teardown does not rebuild anything.

On a pull request, a `check` job runs without any AWS credentials. It runs `terraform fmt` and `validate` with no backend, `packer fmt` and `validate`, an Ansible syntax check and `ansible-lint`. On a push to `main`, a `deploy` job runs in a GitHub environment called `assignment2`. That environment holds the session credentials, which I refresh at the start of each lab session with `./scripts/refresh-gha-creds.sh abid-mohaimin/acs730 assignment2`.

The deploy job installs all its tools first. Then it runs `terraform init`, `plan` and `apply`. The very next step is the converge, with nothing in between. The converge step does three things. It checks that the inventory found the same number of web hosts that Terraform created. It waits for the SSM agent with a ping loop, because `apply` returns before the agent has registered. Then it runs the playbook. A last step curls every server and fails unless each one returns HTTP 200. Without that step, a converge that found zero hosts would still show green.

### 5.3 The evidence run

Before the evidence run I destroyed the instances from the workstation, so the pipeline had to build them from nothing. I merged PR #11 and that push started run 47249491513. `evidence/pipeline-run.png` shows the green job with `terraform apply` and the converge step directly under it.

| Step | Time |
|---|---|
| Install Ansible, collections and boto3 | 35 s |
| terraform apply | 21 s |
| Converge with Ansible over SSM | 1 min 25 s |
| HTTP 200 check | 2 s |
| Whole deploy job | 2 min 45 s |

The log showed `inventory found 2 of 2 web hosts`, and both hosts ended with `changed=7 failed=0`. The first ping worked, so the wait loop never had to wait. The SSM agents had already registered by the time the converge step started.

The run log also showed two warnings that I did not ignore. The runner had installed the newest `amazon.aws` collection, which does not officially support the ansible-core version I used. It also said the `tags` host variable my inventory groups on is deprecated and could be removed in a release after 2026-12-01. A future release could have made `role_web` empty and broken the pipeline without any change on my side. I pinned both collections in `requirements.yml` to the versions that produced my evidence. The next deploy, run 47252120305 after PR #12, passed with the pinned versions. The whole job took 1 minute 32 seconds, compared with 2 minutes 45 seconds the first time.

## 6. Golden AMI (Task 5)

`packer/web.pkr.hcl` builds the golden AMI from the workstation. It starts from the same Amazon Linux 2023 family that Terraform uses. It runs the same `webserver` role through the Packer Ansible provisioner, unchanged. The only difference is `--extra-vars webserver_build_tag=golden-ami`, so the page shows which path built it.

I kept the build as locked down as the pipeline. By default, Packer creates a temporary security group that opens port 22 to the whole internet. I avoided that. The builder reuses my port-80-only security group, and Packer's SSH runs through Session Manager instead. Packer's own SSM tunnel only accepts one connection, so Ansible cannot share it. HashiCorp documents a fix for this: an inventory template that makes Ansible open its own SSM session through a `ProxyCommand` (HashiCorp, n.d.). I used that pattern. The temporary key pair Packer creates is deleted at the end of the build.

My first build failed after 6 minutes and 12 seconds. The role ran without problems, and the AMI was created. Then Packer tried to change an attribute of the image, and AWS refused with an explicit deny from the Academy's service control policy. The cause was one line I had added, `imds_support = "v2.0"`. It needs `ec2:ModifyImageAttribute`, which the Academy blocks. Packer cleaned up after itself. I then checked with the AWS CLI that no builder instance, key pair or AMI was left behind. I removed the line. Nothing was lost, because Terraform already requires IMDSv2 on every instance it launches.

The second build finished in 5 minutes 44 seconds. The role reported `ok=8 changed=7 failed=0`, the same result as on the converged servers. `packer validate` passed on the workstation for the final template. The pipeline's check job also ran `packer validate` on every pull request that changed the template before the fix. The evidence is `packer-build.txt`, captured during the build, `ami-describe.json`, which shows the image as `available` with its snapshot, and `golden-ami.png` from the EC2 console.

## 7. Boot-time comparison (Task 6)

Before measuring, I fixed the two clock positions so both paths are timed the same way. The clock starts at the instance's EC2 `LaunchTime`, which AWS records when it accepts the launch request. The clock stops at the first HTTP 200 from the instance. A background loop checks once per second. Both measurements use the same script, `scripts/boot-to-ready.sh`. Using `LaunchTime` keeps Terraform's own overhead out of both numbers. For example, Terraform first has to terminate the old instance when it replaces one.

| Path | Launch to first HTTP 200 | Evidence |
|---|---|---|
| Converge on boot (stock AL2023, then Ansible over SSM) | 74 s | `boot-to-ready-ansible.txt` |
| Golden AMI (nginx already installed by Packer) | 18 s | `boot-to-ready-golden.txt` |

The converge path breaks down like this. Terraform returned 12 seconds after launch. The SSM agent answered a ping at 22 seconds. The first HTTP 200 came at 74 seconds, and the converge finished at 77 seconds. The page answered 3 seconds before Ansible finished. nginx starts serving at the service task, and the reload handler only runs after that, at the end of the play. So about 52 of the 74 seconds were Ansible doing real work on the host, including downloading and installing nginx. The golden instance answered 6 seconds after Terraform returned, with nothing to configure.

My first golden measurement was wrong, and I want to be honest about it. It reported 335 seconds. I had exported the AMI ID before the converge run, and my script passed it into that run's `terraform apply`. That apply quietly created the golden instance five minutes early. The golden run then found nothing to create and timed the old instance. I caught it because the `LaunchTime` was earlier than the command itself. I fixed the script in three ways. It now replaces the golden instance so every golden run times a fresh launch. It only passes the AMI ID when a golden instance already exists. It also refuses to print a number for any instance launched before its own apply started. The 18 seconds above comes from the fixed script. The 74 seconds was not affected, because that run launched its own fresh `a2-web-1`.

## 8. Which approach for which team (Task 7)

The golden AMI is about four times faster at boot in my test, 18 seconds against 74. That does not mean Packer is simply better. The work did not disappear. It moved. With converge on boot, about 52 seconds of configuration are paid on every launch. With a golden AMI, that work is paid once, at build time, and my build took 344 seconds. Each launch from the AMI saved about 56 seconds. So the image paid for itself after about six launches. Below that, the converge path costs less in total time.

The two approaches also differ in how fast a change reaches running servers. With my pipeline, a change to the role reaches the existing servers in one deploy run. That took between 1 minute 32 seconds and 2 minutes 45 seconds, and nothing had to be replaced. With a golden AMI, the same change needs a new build of about six minutes. Then every instance has to be replaced with one from the new image. For a patch, the converge model is faster and simpler.

They fail in different ways too. Converge on boot installs whatever version is in the package repository at that moment. Two servers launched a week apart can end up different, and a mirror outage can leave new servers that boot but never serve. I saw a small version of this myself, when an unpinned collection changed under my pipeline. A golden AMI is frozen when it is built. Every instance is identical, and a launch does not depend on any mirror. The downside is that the image goes stale. Security updates released after the build are missing until someone rebuilds it.

For the team that deploys dozens of times a day, I would recommend converge with Ansible from the pipeline, like the one I built. Baking a new AMI for every deploy would cost about six minutes each time. At thirty deploys a day, that is three hours of build time and thirty images and snapshots to clean up. Most of their changes are small, and the pipeline delivers them to running servers in under three minutes. If this team also scales out often, I would add a base image rebuilt on a schedule. It would hold the slow-changing parts like the nginx package, so the boot-time converge stays short.

For the team that deploys once a month, I would recommend the golden AMI. One build a month costs about six minutes, which is nothing. Every instance is identical and serves within seconds of launch, with no dependency on package mirrors at that moment. The monthly rebuild also becomes their patch cycle. If an urgent security fix comes out mid-month, they can still rebuild early, because a build only takes a few minutes.

The same thinking gives the answer for the two common shapes of a fleet. For an autoscaling group, I would use the golden AMI, because boot time matters most when traffic is rising and new instances are needed fast. For a handful of long-lived servers, I would use converge, because they are rarely replaced and changes can be applied in place.

## 9. Cleanup (Task 8)

After the timings I tore everything down from the workstation. `evidence/teardown.txt` records it. `terraform destroy` removed 4 resources: the two web servers, the golden instance and the security group. I then deregistered the AMI and deleted its snapshot as a separate step. AWS does not delete an AMI's snapshots on deregistration unless that is requested (Amazon Web Services, n.d.). The output confirms this: the deregister call returned `"DeleteSnapshotResults": []`. I read the snapshot ID before deregistering, because the AMI is the easiest place to look it up. A final check found zero instances, AMIs, snapshots and security groups left with the `Assignment=a2` tag.

A note on IDs in the evidence. No instance ID or IP address appears anywhere in `assignment2/`. Two evidence files are raw tool output, and they did contain instance IDs when captured. `packer-build.txt` printed the ID of Packer's temporary builder, and the SSM session names included the ID of my workstation. `ami-describe.json` recorded the builder as `SourceInstanceId`. Before submitting, I replaced each of those IDs with a clear label, `<packer-builder-instance>` or `<workstation-instance>`. I changed nothing else in either file. The builder no longer exists, because Packer terminated it at the end of the build.

## 10. Conclusion

The main thing I learned is that both approaches do the same work. They only decide when it is paid for. My numbers made this concrete: 74 seconds against 18 at boot, a 344-second build, and a break-even of about six launches.

Several problems taught me more than the parts that worked first time. The Academy's service control policy blocked one API call at the very end of a six-minute build, even though my template was valid. A policy I cannot see from inside the account can still decide what works. My timing script once measured the wrong instance, and only a sanity check on the clock caught it. I now think every measurement script should refuse to report a number it cannot trust. An unpinned dependency changed on the runner between my workstation runs and my pipeline run. That showed me that "latest" does not belong in a pipeline. Merging still needed `--admin`, because `main` requires old Lab 5 checks that never run outside `lab5/`. The real fix would be required checks that always report. Finally, the Session Manager web terminal garbled long pastes on screen. I moved files to the workstation through S3 instead and checked each one with `md5sum`.

If I did this again, I would pin every dependency from the first commit. I would also build the sanity checks into the timing script before taking the first measurement, not after.

## References

Amazon Web Services. (n.d.). *Deregister an Amazon EC2 AMI*. Amazon EC2 User Guide. https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/deregister-ami.html

Ansible Project. (n.d.-a). *amazon.aws.aws_ec2 inventory: EC2 inventory source*. Ansible Documentation. https://docs.ansible.com/projects/ansible/latest/collections/amazon/aws/aws_ec2_inventory.html

Ansible Project. (n.d.-b). *community.aws.aws_ssm connection: Connect to EC2 instances via AWS Systems Manager*. Ansible Documentation. https://docs.ansible.com/ansible/9/collections/community/aws/aws_ssm_connection.html

HashiCorp. (n.d.). *Ansible provisioner*. Packer Integrations. https://developer.hashicorp.com/packer/integrations/hashicorp/ansible/latest/components/provisioner/ansible
