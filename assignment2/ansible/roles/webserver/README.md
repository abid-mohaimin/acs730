webserver
=========

Installs nginx on Amazon Linux 2023, renders its configuration and a
landing page from templates, and enables the service. Used two ways in
ACS730 Assignment 2: converged onto running instances over SSM by
`../../site.yml`, and baked into a golden AMI by Packer.

Requirements
------------

Amazon Linux 2023 with `dnf` and `systemd`. Become (root) is required.

Role Variables
--------------

Set in `defaults/main.yml`, safe to override:

| Variable | Default | Used in |
|---|---|---|
| `webserver_package` / `webserver_service` | `nginx` | install and service tasks |
| `webserver_port` | `80` | nginx.conf.j2, index.html.j2 |
| `webserver_server_name` | `_` | nginx.conf.j2 |
| `webserver_root` | `/usr/share/nginx/a2` | nginx.conf.j2, document root |
| `webserver_worker_connections` | `512` | nginx.conf.j2 |
| `webserver_site_title`, `webserver_site_owner` | | index.html.j2 |
| `webserver_build_tag` | `ansible-converge` | index.html.j2; Packer sets `golden-ami` |

Fixed in `vars/main.yml`: the config path, the nginx run user and the
mime types path.

Dependencies
------------

None.

Example Playbook
----------------

    - hosts: role_web
      become: true
      roles:
        - webserver

Idempotency
-----------

Every task checks state before acting. The nginx config is validated with
`nginx -t` before it replaces the live file, and the only reload happens
in a handler that fires when that file actually changes. A second run
against a configured host reports `changed=0`.

License
-------

MIT

Author Information
------------------

maamohaimin, ACS730, Seneca Polytechnic.
