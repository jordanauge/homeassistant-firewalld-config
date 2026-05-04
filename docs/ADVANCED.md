# Advanced Features

Advanced configuration options for power users.

## IPv6 Support

The base configuration includes IPv6 chains. To enable IPv6 filtering:

### 1. Enable IPv6 in Docker

Edit `/etc/docker/daemon.json`:

```json
{
  "ipv6": true,
  "fixed-cidr-v6": "fd00::/64"
}
```

Restart Docker:

```bash
sudo systemctl restart docker
```

### 2. Add IPv6 Rules

In `direct.xml`, add IPv6 equivalents:

```xml
<!-- IPv6: Home Assistant -->
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s fd00::/64 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT_V6
</rule>
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s fd00::/64 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT_V6 
  -j LOG --log-prefix "HA_RATE_LIMIT_V6: "
</rule>
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s fd00::/64 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT_V6 
  -j DROP
</rule>
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s fd00::/64 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

## Logging and Monitoring

### Centralized Logging with rsyslog

Send firewall logs to remote server:

```bash
# /etc/rsyslog.d/10-firewall.conf
:msg, contains, "DOCKER" @@remote-server:514
```

### Log Analysis with fail2ban

Ban IPs after repeated blocks:

```ini
# /etc/fail2ban/jail.d/docker-firewall.conf
[docker-firewall]
enabled = true
filter = docker-firewall
logpath = /var/log/messages
maxretry = 5
bantime = 3600
action = iptables-allports[name=docker-firewall]
```

```ini
# /etc/fail2ban/filter.d/docker-firewall.conf
[Definition]
failregex = DOCKER_EXTERNAL_BLOCKED.*SRC=<HOST>
ignoreregex =
```

### Grafana Dashboard

Use Loki or Prometheus to visualize blocked attempts.

## Rate Limiting Strategies

### Per-IP Rate Limiting

Current implementation: Per-service, all IPs combined.

For per-IP limiting, use ipset:

```bash
# Create ipset
sudo ipset create ha_ratelimit hash:ip timeout 60

# In direct.xml
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m set ! --match-set ha_ratelimit src
  -j SET --add-set ha_ratelimit src
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m set --match-set ha_ratelimit src
  -j LOG --log-prefix "HA_PER_IP_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m set --match-set ha_ratelimit src
  -j DROP
</rule>
```

### Dynamic Rate Limiting

Adjust based on time of day using cron:

```bash
# /etc/cron.d/firewall-ratelimit
0 22 * * * root firewall-cmd --permanent --direct --passthrough ipv4 -t nat -R DOCKER-BLOCK 101 ... --hitcount 5
0 8 * * * root firewall-cmd --permanent --direct --passthrough ipv4 -t nat -R DOCKER-BLOCK 101 ... --hitcount 20
```

## Performance Tuning

### Connection Tracking

Increase connection tracking table size for high-traffic servers:

```bash
# /etc/sysctl.d/99-firewall.conf
net.netfilter.nf_conntrack_max = 262144
net.nf_conntrack_max = 262144
```

Apply:

```bash
sudo sysctl -p /etc/sysctl.d/99-firewall.conf
```

### Rule Optimization

- **Minimize logging**: Log only critical events
- **Use ipsets**: For multiple IPs, use ipset instead of multiple rules
- **Order rules**: Most-used services first (lower priority number)

## GeoIP Blocking

Block entire countries (requires geoip database):

```bash
# Install geoip
sudo apt install xtables-addons-common libtext-csv-xs-perl

# Update database
sudo /usr/lib/xtables-addons/xt_geoip_dl
sudo /usr/lib/xtables-addons/xt_geoip_build -D /usr/share/xt_geoip *.csv

# Add rule to block China (CN)
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="50">
  -m geoip --src-cc CN -j LOG --log-prefix "GEOIP_BLOCK_CN: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="51">
  -m geoip --src-cc CN -j DROP
</rule>
```

## Automation and CI/CD

### Ansible Playbook

```yaml
---
- name: Deploy firewalld configuration
  hosts: homeassistant
  become: yes
  tasks:
    - name: Install firewalld
      apt:
        name: firewalld
        state: present

    - name: Copy direct.xml
      copy:
        src: direct.xml
        dest: /etc/firewalld/direct.xml
        owner: root
        group: root
        mode: '0644'
      notify: reload firewalld

    - name: Copy zones
      copy:
        src: "zones/{{ item }}"
        dest: "/etc/firewalld/zones/{{ item }}"
        owner: root
        group: root
        mode: '0644'
      loop:
        - public.xml
        - docker.xml
        - trusted.xml
      notify: reload firewalld

  handlers:
    - name: reload firewalld
      systemd:
        name: firewalld
        state: reloaded
```

### Git Version Control

```bash
cd /etc/firewalld
sudo git init
sudo git add direct.xml zones/*.xml
sudo git commit -m "Initial firewall configuration"
```

### Pre-commit Hook for Validation

```bash
# /etc/firewalld/.git/hooks/pre-commit
#!/bin/bash
xmllint --noout /etc/firewalld/direct.xml
if [ $? -ne 0 ]; then
  echo "XML validation failed"
  exit 1
fi
```

## High Availability

### Clustered Firewalls

For HA setups, sync configuration across nodes:

```bash
# Node 1
sudo rsync -av /etc/firewalld/ node2:/etc/firewalld/
ssh node2 "sudo firewall-cmd --reload"
```

### Configuration Management

Use Puppet, Chef, or SaltStack for large deployments.

## Security Enhancements

### Intrusion Detection with Suricata

Monitor traffic for suspicious patterns:

```yaml
# /etc/suricata/rules/docker.rules
alert tcp any any -> any any (msg:"Docker Port Scan"; flags:S; threshold: type both, track by_src, count 10, seconds 60; sid:1000001;)
```

### SIEM Integration

Forward logs to Splunk, ELK, or Wazuh for correlation.

## Backup and Disaster Recovery

### Automated Backup Script

```bash
#!/bin/bash
# /usr/local/bin/backup-firewall.sh
DATE=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="/var/backups/firewall"
mkdir -p $BACKUP_DIR
tar -czf $BACKUP_DIR/firewall-$DATE.tar.gz /etc/firewalld/
find $BACKUP_DIR -name "firewall-*.tar.gz" -mtime +30 -delete
```

Add to cron:

```bash
0 2 * * * /usr/local/bin/backup-firewall.sh
```

### Restore Procedure

```bash
sudo systemctl stop firewalld
sudo tar -xzf /var/backups/firewall/firewall-YYYYMMDD-HHMMSS.tar.gz -C /
sudo systemctl start firewalld
```

## See Also

- [Installation Guide](INSTALLATION.md)
- [Security Model](SECURITY.md)
- [Troubleshooting](TROUBLESHOOTING.md)
- [Adding Services](SERVICES.md)
