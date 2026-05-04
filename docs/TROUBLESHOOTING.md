# Troubleshooting Guide

Common issues and solutions for firewalld with Docker configuration.

## Quick Diagnostics

Run these commands first:

```bash
# 1. Check firewalld status
sudo firewall-cmd --state

# 2. Check configuration validity
sudo firewall-cmd --check-config

# 3. List active rules
sudo iptables -t nat -L DOCKER-BLOCK -n -v

# 4. Check Docker filter chains (Docker 24+)
sudo iptables -t filter -L DOCKER-FORWARD -n 2>/dev/null && echo "chains OK" || echo "CHAINS MISSING - see below"

# 5. Check logs
sudo journalctl -u firewalld -n 50
sudo journalctl | grep DOCKER | tail -20
```

## Common Issues

### Issue: Docker Networks Broken After firewalld Restart (Docker 24+)

**Symptoms:**
- Container internet access stops after `systemctl restart firewalld` or `firewall-cmd --reload`
- `docker network create` fails with `No chain/target/match by that name`
- Backend services return timeouts; logs show database/connection errors
- `docker run --rm alpine ping 8.8.8.8` fails from custom bridge networks but works from `--network host`

**Cause:**

Docker 24+ introduced new filter chains (`DOCKER-FORWARD`, `DOCKER-BRIDGE`, `DOCKER-CT`,
`DOCKER-ISOLATION-STAGE-1`, `DOCKER-ISOLATION-STAGE-2`, `DOCKER-USER`). When firewalld
reloads it flushes and rebuilds iptables from `direct.xml`. If these chains are not declared
there, they disappear and Docker can't route traffic or create networks.

**Check:**

```bash
sudo iptables -t filter -L DOCKER-FORWARD -n 2>/dev/null && echo "OK" || echo "MISSING"
```

**Fix (permanent — requires `systemd/docker-after-firewalld.service` from this repo):**

```bash
# 1. Verify direct.xml has all filter chain declarations (already included in this repo)
grep "DOCKER-FORWARD" /etc/firewalld/direct.xml

# 2. Install the Docker restart hook
sudo cp systemd/docker-after-firewalld.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now docker-after-firewalld.service

# 3. Reload firewalld to apply the new direct.xml
sudo firewall-cmd --reload
# Docker will restart automatically (~10-15s)
```

**Immediate recovery (no Docker restart needed, no sudo on docker):**

```bash
docker run --rm --privileged --pid=host alpine \
  nsenter -t 1 -m -n -- sh -c '
    for chain in DOCKER DOCKER-USER DOCKER-FORWARD DOCKER-BRIDGE DOCKER-CT \
                 DOCKER-ISOLATION-STAGE-1 DOCKER-ISOLATION-STAGE-2; do
      /usr/sbin/iptables-nft -t filter -N $chain 2>/dev/null; true
    done
    /usr/sbin/iptables-nft -t filter -I FORWARD 1 -j DOCKER-FORWARD 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -I FORWARD 2 -j DOCKER-USER 2>/dev/null; true
    /usr/sbin/iptables-nft -t nat -N DOCKER 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-ISOLATION-STAGE-1 -j RETURN 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-USER -j RETURN 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-FORWARD -j DOCKER-ISOLATION-STAGE-1 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-FORWARD -j DOCKER-BRIDGE 2>/dev/null; true
    echo "Chains restored"
  '
# Then recreate any network that was deleted during the incident:
docker network create --driver bridge my-network
```

---

### Issue: Service Not Accessible from Local Network

**Symptoms**:
- Cannot reach Docker service from your computer
- Connection timeout or refused

**Diagnosis**:

```bash
# Check if rule exists
sudo iptables -t nat -L DOCKER-BLOCK -n -v | grep PORT

# Check source IP
ip addr show
```

**Solutions**:

1. **Wrong source network** - Your IP doesn't match the rule

   Edit `/etc/firewalld/direct.xml`:
   ```xml
   -s YOUR_ACTUAL_NETWORK/MASK -p tcp -m tcp --dport PORT -j DOCKER
   ```

2. **Rule not loaded** - Reload firewalld

   ```bash
   sudo firewall-cmd --reload
   ```

3. **Docker not running** - Start Docker

   ```bash
   docker ps  # Should show containers
   sudo systemctl start docker
   ```

### Issue: Service Accessible from Internet

**Symptoms**:
- External scan shows port open
- Can access from mobile data

**Diagnosis**:

```bash
# Check for bypass rules
sudo iptables -t nat -L DOCKER -n -v
sudo iptables -t nat -L PREROUTING -n -v

# Check cloud provider firewall
# (AWS Security Groups, GCP Firewall Rules, etc.)
```

**Solutions**:

1. **Cloud firewall open** - Close ports in cloud provider console

2. **Missing source restriction** - Add `-s` filter

   In `direct.xml`:
   ```xml
   -s 192.168.1.0/24 -p tcp -m tcp --dport PORT -j DOCKER
   ```

3. **Docker published to 0.0.0.0** - Not a problem if firewalld rules correct

### Issue: Rate Limiting Too Aggressive

**Symptoms**:
- Legitimate requests blocked
- "RATE_LIMIT" in logs frequently

**Diagnosis**:

```bash
# Check rate limit logs
sudo journalctl | grep RATE_LIMIT | tail -20
```

**Solution**:

Increase `--hitcount` in your service rules:

```xml
<!-- Change from 20 to 50 -->
-m recent --update --seconds 60 --hitcount 50 --name SERVICE_LIMIT
```

### Issue: SSH Locked Out

**Symptoms**:
- Cannot SSH after enabling firewalld
- Connection timeout

**Solution (from console/KVM access)**:

```bash
# Add your IP to trusted zone
sudo firewall-cmd --zone=trusted --add-source=YOUR_IP/32
sudo firewall-cmd --runtime-to-permanent

# Or disable firewalld temporarily
sudo systemctl stop firewalld
```

**Prevention**: Always add your management IP to trusted zone first.

### Issue: Docker Containers Lose Network

**Symptoms**:
- Containers can't reach internet
- DNS resolution fails

**Diagnosis**:

```bash
# Check Docker network
docker network inspect hassio | grep Subnet

# Compare with direct.xml
grep "172.30" /etc/firewalld/direct.xml
```

**Solution**:

Update Docker network CIDR in `direct.xml`:

```xml
<!-- Update to match your Docker network -->
-s 172.30.32.0/23 -d 172.30.32.0/23 -j MASQUERADE
```

### Issue: firewalld Won't Start

**Symptoms**:
- `systemctl start firewalld` fails
- Error in logs

**Diagnosis**:

```bash
sudo journalctl -u firewalld -n 50
sudo firewall-cmd --check-config
```

**Common Causes & Solutions**:

1. **Syntax error in XML**

   ```bash
   # Validate XML
   xmllint --noout /etc/firewalld/direct.xml
   ```

   Fix syntax errors, reload.

2. **Conflicting firewall (ufw)**

   ```bash
   sudo systemctl disable ufw
   sudo apt remove ufw
   ```

3. **Missing dependencies**

   ```bash
   sudo apt install iptables nftables python3-firewall
   ```

### Issue: Configuration Not Persistent

**Symptoms**:
- Rules disappear after reboot
- Must manually reload after restart

**Solution**:

Files must be in `/etc/firewalld/`, not `/usr/lib/firewalld/`:

```bash
# Check file location
ls -l /etc/firewalld/direct.xml

# If not found, copy again
sudo cp direct.xml /etc/firewalld/
```

### Issue: Logs Flooding

**Symptoms**:
- Gigabytes of logs
- Disk space filling up

**Solution**:

Reduce logging rate in `direct.xml`:

```xml
<!-- Change from 5/min to 1/min -->
-m limit --limit 1/min 
-j LOG --log-prefix "DOCKER_EXTERNAL_BLOCKED: "
```

Or disable logging entirely (not recommended):

```xml
<!-- Comment out or remove LOG rules -->
<!-- <rule ...> ... -j LOG ... </rule> -->
```

### Issue: Inter-Container Communication Broken

**Symptoms**:
- Containers can't talk to each other
- Database connection from app fails

**Diagnosis**:

```bash
# Check DOCKER-USER rules
sudo iptables -L DOCKER-USER -n -v
```

**Solution**:

Verify same-subnet rule in `direct.xml`:

```xml
<rule ipv="ipv4" table="nat" chain="POSTROUTING" priority="0">
  -s 172.30.32.0/23 -d 172.30.32.0/23 -j MASQUERADE
</rule>
```

And in `zones/docker.xml`:

```xml
<rule family="ipv4">
  <source address="172.30.32.0/23"/>
  <destination address="172.30.32.0/23"/>
  <accept/>
</rule>
```

## Debugging Commands

### View All NAT Rules

```bash
sudo iptables -t nat -L -n -v
```

### View All Filter Rules

```bash
sudo iptables -t filter -L -n -v
```

### Watch Live Packets

```bash
# Watch specific port
sudo tcpdump -i any port 8123

# Watch Docker interface
sudo tcpdump -i docker0
```

### Test from Specific Source

```bash
# From local machine, spoof source
sudo hping3 -S -p 8123 -a 192.168.1.100 YOUR_SERVER
```

### Check Recent Connections

```bash
cat /proc/net/xt_recent/HA_LIMIT
```

## Performance Issues

### High CPU Usage

**Cause**: Too many rules or logging

**Solution**:

1. Reduce log rate
2. Consolidate rules
3. Use ipsets for multiple IPs

### Slow Connection Establishment

**Cause**: Rate limiting check

**Solution**: Acceptable trade-off for security. If critical, adjust `--seconds`:

```xml
<!-- Faster check: 10 seconds instead of 60 -->
-m recent --update --seconds 10 --hitcount 20
```

## Getting Help

If issues persist:

1. **Collect diagnostics**:

   ```bash
   sudo firewall-cmd --state
   sudo firewall-cmd --check-config
   sudo iptables -t nat -L -n -v > iptables-nat.txt
   sudo iptables -t filter -L -n -v > iptables-filter.txt
   sudo journalctl -u firewalld -n 100 > firewalld.log
   ```

2. **Create GitHub issue**: [github.com/jordanauge/homeassistant-firewalld-config/issues](https://github.com/jordanauge/homeassistant-firewalld-config/issues)

3. **Include**:
   - OS and version
   - firewalld version: `firewall-cmd --version`
   - Docker version: `docker --version`
   - Anonymized configuration files
   - Diagnostic output

## See Also

- [Installation Guide](INSTALLATION.md)
- [Security Model](SECURITY.md)
- [Adding Services](SERVICES.md)
- [Advanced Features](ADVANCED.md)
