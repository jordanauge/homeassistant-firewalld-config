# fail2ban Configuration for Home Assistant Firewall

This directory contains fail2ban jails for protecting Home Assistant and related services from brute force attacks.

## Why fail2ban?

fail2ban provides **dynamic blocking** based on failed authentication attempts:

- **Firewall rules** (direct.xml) = Static allow/deny lists
- **fail2ban** = Dynamic blocking based on behavior
- **Together** = Defense in depth

### Attack Scenario Without fail2ban

```
Attacker: curl http://your-ip:8123/api (wrong token)
Firewall: ✅ Allowed (port 8123 is in direct.xml)
HA: ❌ 401 Unauthorized
Result: Attacker tries 10,000 more times...
```

### With fail2ban

```
Attacker: 5 failed auth attempts
fail2ban: 🔒 BAN source IP for 1 hour
Firewall: ❌ New DROP rule added
HA: Never sees the traffic
Result: Attacker blocked after 5 attempts
```

## Installation

### 1. Install fail2ban

**Debian/Ubuntu:**
```bash
sudo apt-get update
sudo apt-get install fail2ban
```

**Red Hat/CentOS/Fedora:**
```bash
sudo yum install fail2ban
# or
sudo dnf install fail2ban
```

### 2. Deploy Jails

```bash
# Copy jail configurations
sudo cp jail.d/*.conf /etc/fail2ban/jail.d/

# Copy filter definitions
sudo cp filter.d/*.conf /etc/fail2ban/filter.d/

# Restart fail2ban
sudo systemctl restart fail2ban
sudo systemctl enable fail2ban
```

### 3. Verify Installation

```bash
# Check fail2ban status
sudo fail2ban-client status

# Should show:
# |- Number of jail:      3
# `- Jail list:   homeassistant, sshd, docker-block

# Check specific jail
sudo fail2ban-client status homeassistant
```

## Jails Included

### 1. Home Assistant Authentication

**File:** `jail.d/homeassistant.conf`

**Protects against:**
- Brute force API token guessing
- Web UI login attempts
- Invalid authentication requests

**Trigger:** 5 failed attempts in 10 minutes  
**Action:** Ban for 1 hour  
**Scope:** All IPs (including local network)

**Example log match:**
```
2024-10-16 12:34:56 WARNING (MainThread) [homeassistant.components.http.ban] 
Login attempt or request with invalid authentication from 192.168.1.100
```

### 2. SSH Protection

**File:** `jail.d/sshd.conf`

**Protects against:**
- SSH brute force attacks
- Password guessing
- Public key authentication failures

**Trigger:** 3 failed attempts in 10 minutes  
**Action:** Ban for 24 hours  
**Scope:** All IPs

**Uses:** Built-in `sshd` filter

### 3. Docker Firewall Blocks

**File:** `jail.d/docker-block.conf`

**Protects against:**
- Port scanning
- Attempts to access blocked ports
- Reconnaissance attacks

**Trigger:** 10 blocked attempts in 5 minutes  
**Action:** Ban for 4 hours  
**Scope:** All IPs

**Example log match:**
```
Oct 16 12:34:56 hostname kernel: DOCKER-BLOCK-v4: IN=eth0 OUT= 
SRC=1.2.3.4 DST=192.168.1.10 PROTO=TCP DPT=9000
```

## Configuration Customization

### Adjust Ban Times

Edit `/etc/fail2ban/jail.d/homeassistant.conf`:

```ini
[homeassistant]
# Increase ban time to 24 hours
bantime = 86400

# Decrease to 30 minutes for testing
bantime = 1800

# Permanent ban
bantime = -1
```

### Adjust Thresholds

```ini
[homeassistant]
# More lenient: 10 attempts in 30 minutes
maxretry = 10
findtime = 1800

# More strict: 3 attempts in 5 minutes
maxretry = 3
findtime = 300
```

### Whitelist IPs

Edit `/etc/fail2ban/jail.local`:

```ini
[DEFAULT]
# Never ban these IPs (your phone, laptop, etc.)
ignoreip = 127.0.0.1/8 ::1 192.168.1.50 192.168.1.51
```

### Email Notifications

```ini
[DEFAULT]
# Email settings
destemail = admin@example.com
sender = fail2ban@yourhostname
sendername = Fail2Ban

# Enable email action
action = %(action_mwl)s
```

## Integration with Firewall

fail2ban works with both firewalld and iptables:

### With Firewalld (Automatic)

fail2ban detects firewalld and uses `firewallcmd-rich-rules` action:

```bash
# View current bans
sudo firewall-cmd --list-rich-rules

# You'll see:
# rule family="ipv4" source address="1.2.3.4" reject
```

### With iptables (Bootstrap)

If using iptables-persistent, fail2ban creates temporary rules:

```bash
# View current bans
sudo iptables -L f2b-homeassistant -n -v
```

**Important:** Bans are temporary! They don't persist in:
- `/etc/iptables/rules.v4` (bootstrap)
- `/etc/firewalld/direct.xml` (firewalld)

This is intentional - bans expire after ban time.

## Monitoring and Management

### View Banned IPs

```bash
# All jails
sudo fail2ban-client banned

# Specific jail
sudo fail2ban-client get homeassistant banip
```

### Manually Ban/Unban

```bash
# Ban an IP
sudo fail2ban-client set homeassistant banip 1.2.3.4

# Unban an IP
sudo fail2ban-client set homeassistant unbanip 1.2.3.4

# Unban all from a jail
sudo fail2ban-client unban --all
```

### View Logs

```bash
# fail2ban activity
sudo journalctl -u fail2ban -f

# Recent bans
sudo tail -f /var/log/fail2ban.log

# Statistics
sudo fail2ban-client status homeassistant
```

### Ban Statistics

```bash
# Total bans in last 24 hours
sudo journalctl -u fail2ban --since "24 hours ago" | grep "Ban "

# Top banned IPs
sudo zgrep "Ban " /var/log/fail2ban.log* | awk '{print $NF}' | sort | uniq -c | sort -rn | head -10
```

## Testing

### Test Home Assistant Jail

1. **Generate failed login attempts:**

```bash
# From another machine
for i in {1..10}; do
  curl -H "Authorization: Bearer invalid_token" http://YOUR_IP:8123/api/
  sleep 1
done
```

2. **Check fail2ban:**

```bash
sudo fail2ban-client status homeassistant

# Should show:
# `- Currently banned: 1
# `- Banned IP list:   YOUR_TEST_IP
```

3. **Verify firewall block:**

```bash
# With firewalld
sudo firewall-cmd --list-rich-rules | grep YOUR_TEST_IP

# With iptables
sudo iptables -L f2b-homeassistant -n -v | grep YOUR_TEST_IP
```

### Test Docker Block Jail

1. **Generate port scan:**

```bash
# From another machine (requires nmap)
nmap -p 1-1000 YOUR_IP
```

2. **Check kernel logs:**

```bash
sudo journalctl -k | grep "DOCKER-BLOCK"
```

3. **Wait for ban (10 attempts in 5 minutes):**

```bash
sudo fail2ban-client status docker-block
```

## Advanced Configuration

### Rate Limiting vs fail2ban

You have THREE layers of protection:

1. **iptables rate limiting** (in direct.xml)
   - Connection limits (e.g., 100 concurrent connections)
   - Applied immediately
   - Per-port protection

2. **fail2ban** (behavior-based)
   - Authentication failures
   - Banned for hours/days
   - Cross-port protection

3. **Application-level** (Home Assistant)
   - Rate limiting in HA configuration
   - Account lockouts
   - 2FA enforcement

**Example attack flow:**

```
1. Attacker opens 1000 connections/sec
   → iptables: ❌ Rate limit (>100 concurrent)

2. Attacker tries 10 passwords slowly
   → HA: ❌ Authentication failed
   → fail2ban: 🔒 BAN after 5 attempts

3. Attacker waits 1 hour (ban expires)
   → Still blocked by iptables rate limit
   → Still fails HA authentication
```

### Fail2ban + Home Assistant Notifications

Send HA notifications when IPs are banned:

1. **Create action script:**

```bash
sudo nano /etc/fail2ban/action.d/homeassistant-notify.conf
```

```ini
[Definition]
actionstart =
actionstop =
actioncheck =
actionban = curl -X POST -H "Authorization: Bearer YOUR_HA_TOKEN" \
            -H "Content-Type: application/json" \
            -d '{"title": "fail2ban Alert", "message": "Banned <ip> from <name>"}' \
            http://localhost:8123/api/services/persistent_notification/create
actionunban =

[Init]
```

2. **Use in jail:**

```ini
[homeassistant]
action = %(action_)s
         homeassistant-notify[name=homeassistant]
```

### Integration with Crowdsec

For coordinated defense:

```bash
# Install crowdsec
curl -s https://install.crowdsec.net | sudo bash

# Install fail2ban bouncer
sudo apt-get install crowdsec-firewall-bouncer-iptables

# Share ban data with community
sudo cscli console enroll YOUR_ENROLLMENT_KEY
```

## Security Considerations

### Don't Ban Yourself

**Always whitelist your management IPs:**

```ini
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1 
           192.168.1.0/24        # Your home network
           10.0.0.50             # Your phone (static IP)
           YOUR_VPN_IP           # Your VPN exit node
```

### Ban Time Strategy

**Home networks:**
- Short bans (1 hour) - Might be family member typo
- Lower thresholds (10 attempts)

**Cloud/VPS:**
- Long bans (24 hours to permanent)
- Strict thresholds (3 attempts)
- Consider GeoIP blocking

### Log Retention

```ini
[DEFAULT]
# Keep ban database for 30 days
dbpurgeage = 2592000

# Useful for analyzing attack patterns
```

### IPv6 Support

All jails support both IPv4 and IPv6:

```bash
# View IPv6 bans
sudo fail2ban-client get homeassistant banip | grep ":"
```

## Troubleshooting

### Jail Not Starting

```bash
# Test jail configuration
sudo fail2ban-client -d

# Test regex filter
sudo fail2ban-regex /var/log/home-assistant/home-assistant.log \
     /etc/fail2ban/filter.d/homeassistant.conf
```

### Not Detecting Failures

1. **Check log file path:**

```bash
# Verify Home Assistant log location
ls -l /var/log/home-assistant/home-assistant.log

# Update jail if different:
logpath = /your/actual/log/path
```

2. **Test regex manually:**

```bash
sudo fail2ban-regex /var/log/home-assistant/home-assistant.log \
     'Login attempt or request with invalid authentication from <HOST>'
```

3. **Check log level:**

Home Assistant must log authentication failures:

```yaml
# configuration.yaml
logger:
  default: info
  logs:
    homeassistant.components.http.ban: warning
```

### Bans Not Applied

```bash
# Check firewall backend
sudo fail2ban-client get homeassistant action

# Should show: firewallcmd-rich-rules or iptables-multiport

# Test manual ban
sudo fail2ban-client set homeassistant banip 1.2.3.4

# Verify in firewall
sudo firewall-cmd --list-rich-rules
```

## Performance Impact

fail2ban is lightweight:
- Memory: ~10-20 MB
- CPU: <1% (log scanning)
- Disk: Minimal (database only)

**Scaling:**
- 100 bans/day: No impact
- 1000 bans/day: Negligible impact
- 10000 bans/day: Consider using ipset

## When to Use fail2ban

### Recommended For

- ✅ Any internet-exposed Home Assistant
- ✅ Cloud/VPS deployments (CRITICAL)
- ✅ Public IP without VPN
- ✅ Weak passwords (though you should fix that!)
- ✅ Port forwarding setups

### Optional For

- ⚠️ VPN-only access (less attack surface)
- ⚠️ Very small home network (few devices)
- ⚠️ Development/testing systems

### Not Needed For

- ❌ No external access (localhost only)
- ❌ Behind Cloudflare with "I'm Under Attack" mode
- ❌ Already using commercial DDoS protection

## Integration with UI

The firewall-manager UI includes fail2ban integration:

1. **Status Dashboard** - Shows ban counts and statistics
2. **Banned IPs Viewer** - List currently banned IPs
3. **Manual Ban/Unban** - Quick actions for IP management
4. **Ban History** - Charts and trends
5. **One-Click Setup** - Wizard to install and configure

See [../../firewall-manager/README.md](../../firewall-manager/README.md) for UI features.

## References

- [fail2ban Official Documentation](https://fail2ban.readthedocs.io/)
- [Home Assistant Authentication](https://www.home-assistant.io/docs/authentication/)
- [SECURITY-REVIEW.md](../../SECURITY-REVIEW.md) - Why fail2ban is recommended
- [SECURITY-MODES.md](../../docs/SECURITY-MODES.md) - Defense in depth strategy
