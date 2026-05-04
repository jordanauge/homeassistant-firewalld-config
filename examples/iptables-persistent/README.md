# iptables-persistent Bootstrap Installation Guide

This directory contains bootstrap firewall rules that load **BEFORE** firewalld starts, providing protection even if firewalld fails to start.

## Why Bootstrap Rules?

As documented in [FAILURE-MODES.md](../../docs/FAILURE-MODES.md), the firewalld-only approach has one critical gap:

**If firewalld never starts (boot failure, missing service, etc.), there's NO protection.**

Bootstrap rules provide a safety net using `iptables-persistent` (Debian/Ubuntu) or equivalent.

## Defense-in-Depth Architecture

```
┌─────────────────────────────────────────────┐
│ Layer 1: Bootstrap (iptables-persistent)   │ ← Loads at boot
│ - Critical services only                    │ ← Minimal rules
│ - Simple, static rules                      │ ← High reliability
│ - Survives firewalld failure                │
├─────────────────────────────────────────────┤
│ Layer 2: Firewalld (direct.xml)            │ ← Normal operation
│ - Full service catalog                      │ ← Complete rules
│ - Dynamic management                        │ ← Flexibility
│ - UI-managed configuration                  │
└─────────────────────────────────────────────┘
```

## Installation Methods

### Option A: iptables-persistent Package (Recommended)

#### 1. Install Package

**Debian/Ubuntu:**
```bash
sudo apt-get update
sudo apt-get install iptables-persistent
```

**Red Hat/CentOS/Fedora:**
```bash
sudo yum install iptables-services
# or
sudo dnf install iptables-services
```

#### 2. Customize Rules

**Edit the rules files:**
```bash
sudo nano rules.v4
sudo nano rules.v6
```

**CRITICAL: Update network ranges:**
- Replace `LOCAL_NETWORK/24` with your actual IPv4 network (e.g., `192.168.1.0/24`)
- Replace `LOCAL_NETWORK_V6/64` with your actual IPv6 network (e.g., `fd00::/64`)

**Enable additional services if needed:**
- Uncomment SSH rules if you need external SSH access
- Uncomment HTTPS rules if you run a reverse proxy
- Add custom services following the same pattern

#### 3. Deploy Rules

**Debian/Ubuntu:**
```bash
sudo cp rules.v4 /etc/iptables/rules.v4
sudo cp rules.v6 /etc/iptables/rules.v6

# Test loading
sudo iptables-restore < /etc/iptables/rules.v4
sudo ip6tables-restore < /etc/iptables/rules.v6

# Enable service
sudo systemctl enable netfilter-persistent
sudo systemctl restart netfilter-persistent
```

**Red Hat/CentOS/Fedora:**
```bash
sudo cp rules.v4 /etc/sysconfig/iptables
sudo cp rules.v6 /etc/sysconfig/ip6tables

# Test loading
sudo iptables-restore < /etc/sysconfig/iptables
sudo ip6tables-restore < /etc/sysconfig/ip6tables

# Enable service
sudo systemctl enable iptables
sudo systemctl enable ip6tables
sudo systemctl start iptables
sudo systemctl start ip6tables
```

#### 4. Verify Bootstrap Rules

```bash
# Check IPv4 NAT rules
sudo iptables -t nat -L DOCKER-BLOCK -n -v

# Check IPv6 NAT rules
sudo ip6tables -t nat -L DOCKER-BLOCK -n -v

# You should see your Home Assistant rule and the DROP rule
```

### Option B: Custom Systemd Service

If you don't want to install `iptables-persistent`:

#### 1. Create Service File

```bash
sudo nano /etc/systemd/system/bootstrap-firewall.service
```

```ini
[Unit]
Description=Bootstrap Firewall Rules
Before=firewalld.service docker.service
DefaultDependencies=no

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/load-bootstrap-firewall.sh
ExecStop=/usr/local/sbin/flush-bootstrap-firewall.sh

[Install]
WantedBy=multi-user.target
```

#### 2. Create Load Script

```bash
sudo nano /usr/local/sbin/load-bootstrap-firewall.sh
sudo chmod +x /usr/local/sbin/load-bootstrap-firewall.sh
```

```bash
#!/bin/bash
# Load bootstrap firewall rules

RULES_DIR="/etc/firewall-bootstrap"

if [ -f "$RULES_DIR/rules.v4" ]; then
    iptables-restore < "$RULES_DIR/rules.v4"
    echo "Bootstrap IPv4 rules loaded"
fi

if [ -f "$RULES_DIR/rules.v6" ]; then
    ip6tables-restore < "$RULES_DIR/rules.v6"
    echo "Bootstrap IPv6 rules loaded"
fi
```

#### 3. Deploy

```bash
# Create rules directory
sudo mkdir -p /etc/firewall-bootstrap

# Copy customized rules
sudo cp rules.v4 /etc/firewall-bootstrap/
sudo cp rules.v6 /etc/firewall-bootstrap/

# Enable service
sudo systemctl daemon-reload
sudo systemctl enable bootstrap-firewall.service
sudo systemctl start bootstrap-firewall.service
```

### Option C: Network Interface Hook

For systems with ifupdown:

```bash
sudo nano /etc/network/if-pre-up.d/firewall-bootstrap
sudo chmod +x /etc/network/if-pre-up.d/firewall-bootstrap
```

```bash
#!/bin/bash
# Load on interface up

iptables-restore < /etc/firewall-bootstrap/rules.v4
ip6tables-restore < /etc/firewall-bootstrap/rules.v6
```

## Testing Bootstrap Protection

### Test 1: Simulate firewalld Failure

```bash
# Stop firewalld
sudo systemctl stop firewalld

# Verify bootstrap rules still present
sudo iptables -t nat -L DOCKER-BLOCK -n -v
sudo ip6tables -t nat -L DOCKER-BLOCK -n -v

# Test from another machine
curl http://YOUR_IP:8123  # Should work (Home Assistant)
curl http://YOUR_IP:9000  # Should timeout (Portainer not in bootstrap)

# Restart firewalld
sudo systemctl start firewalld
```

### Test 2: Simulate Boot Failure

```bash
# Mask firewalld (prevents starting)
sudo systemctl mask firewalld

# Reboot
sudo reboot

# After reboot, verify bootstrap rules are active
sudo iptables -t nat -L DOCKER-BLOCK -n -v

# Unmask firewalld
sudo systemctl unmask firewalld
sudo systemctl start firewalld
```

### Test 3: Verify Layer Interaction

```bash
# Both layers should coexist peacefully
sudo iptables -t nat -L PREROUTING -n -v

# You should see:
# 1. Bootstrap rules (from iptables-persistent)
# 2. Firewalld rules (from direct.xml)
# Both jump to DOCKER-BLOCK at priority 0
```

## Logs and Monitoring

### View Blocked Attempts

```bash
# Bootstrap logs (if blocked before firewalld loads)
sudo journalctl -k | grep "BOOTSTRAP-BLOCK"

# Firewalld logs (normal operation)
sudo journalctl -k | grep "DOCKER-BLOCK"
```

### Integration with fail2ban

See [../fail2ban/README.md](../fail2ban/README.md) for automatic banning of repeat offenders.

## Maintenance

### Updating Bootstrap Rules

When you add services to firewalld `direct.xml`, decide if they should be in bootstrap:

**Add to bootstrap if:**
- Service is CRITICAL (Home Assistant, SSH)
- You need protection during firewalld restart
- Running on cloud/VPS (higher risk)

**Don't add to bootstrap if:**
- Service is optional (media servers, etc.)
- You want simpler bootstrap (recommended)
- Home network only (lower risk)

### Sync with Firewalld

```bash
# After updating bootstrap rules
sudo iptables-restore < /etc/iptables/rules.v4
sudo ip6tables-restore < /etc/iptables/rules.v6

# Verify both layers
sudo iptables -t nat -L DOCKER-BLOCK -n -v | grep -A5 "Chain DOCKER-BLOCK"
```

## Security Considerations

### Rate Limiting in Bootstrap

Bootstrap rules include rate limiting:
- Home Assistant: Max 100 concurrent connections per IP
- SSH: Max 10 attempts per hour per IP

This is INDEPENDENT of firewalld rate limiting, providing defense in depth.

### IPv6 Protection

**CRITICAL:** Bootstrap rules include IPv6. If you skip IPv6 rules:

```bash
# Attacker bypasses your firewall:
curl -6 http://[your-ipv6]:9000  # Access Portainer without protection!
```

**If you don't use IPv6, DISABLE IT:**

```bash
sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1
sudo sysctl -w net.ipv6.conf.default.disable_ipv6=1

# Make permanent:
echo "net.ipv6.conf.all.disable_ipv6 = 1" | sudo tee -a /etc/sysctl.conf
echo "net.ipv6.conf.default.disable_ipv6 = 1" | sudo tee -a /etc/sysctl.conf
```

### Minimal Bootstrap Principle

Bootstrap rules should be MINIMAL:
- Only critical services
- Simple rules (avoid complex matching)
- High reliability over flexibility

This ensures bootstrap doesn't fail and provides basic protection.

## Troubleshooting

### Bootstrap Rules Not Loading

```bash
# Check service status
sudo systemctl status netfilter-persistent
# or
sudo systemctl status iptables

# Check for syntax errors
sudo iptables-restore -t < rules.v4
sudo ip6tables-restore -t < rules.v6
```

### Conflict with Firewalld

```bash
# Verify load order
sudo systemctl list-dependencies firewalld.service

# Bootstrap should load BEFORE firewalld
```

### Rules Disappear After Reboot

```bash
# Ensure service is enabled
sudo systemctl is-enabled netfilter-persistent
# or
sudo systemctl is-enabled iptables

# If disabled:
sudo systemctl enable netfilter-persistent
```

## When to Use Bootstrap Rules

### Recommended For:
- ✅ Cloud/VPS deployments (CRITICAL)
- ✅ Public-facing Home Assistant
- ✅ Untrusted networks
- ✅ Production systems
- ✅ High-security requirements

### Optional For:
- ⚠️ Home networks behind router firewall
- ⚠️ Trusted LAN only
- ⚠️ Development/testing systems

### Not Needed For:
- ❌ Docker networks only (no host exposure)
- ❌ Completely air-gapped systems

## Next Steps

1. **Customize** `rules.v4` and `rules.v6` with your network ranges
2. **Install** using Option A (iptables-persistent) - most reliable
3. **Test** using the testing procedures above
4. **Install firewalld** and load `direct.xml` for full protection
5. **Setup fail2ban** for dynamic blocking (see ../fail2ban/)
6. **Monitor logs** to ensure both layers are working

## References

- [FAILURE-MODES.md](../../docs/FAILURE-MODES.md) - Why bootstrap is needed
- [SECURITY-REVIEW.md](../../SECURITY-REVIEW.md) - Security analysis
- [SECURITY-MODES.md](../../docs/SECURITY-MODES.md) - Security mode comparison
