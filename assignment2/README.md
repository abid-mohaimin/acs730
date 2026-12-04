# Assignment 2: Ansible Role, Pipeline Converge and Golden AMI

Md Abid Al Mohaimin (maamohaimin), ACS730, Seneca Polytechnic

The write-up, including the Task 4 connection method (Option A, Ansible over SSM), the boot-time numbers and the comparison, is in [REPORT.md](REPORT.md).

| Folder | What it holds |
|---|---|
| `terraform/` | Two web servers tagged `Assignment=a2`, `Role=web`; an optional golden instance; a port-80-only security group. State key `assignment2/terraform.tfstate`. |
| `ansible/inventory/` | `a2.aws_ec2.yml` dynamic inventory and the SSM connection settings. No host list. |
| `ansible/roles/webserver/` | The nginx role in `ansible-galaxy init` layout. `ansible/site.yml` is the play that calls it. |
| `packer/` | `web.pkr.hcl`, the golden AMI built from the same role. |
| `scripts/` | `boot-to-ready.sh`, the Task 6 timer (EC2 LaunchTime to first HTTP 200). |
| `evidence/` | All captured evidence. |

The workflow is `.github/workflows/assignment2-deploy.yml` at the repository root.

Everything was torn down after the timings; see `evidence/teardown.txt`.
