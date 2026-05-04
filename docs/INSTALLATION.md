# Installation Guide

Complete installation instructions for Home Assistant firewalld configuration.

## Prerequisites

- Linux system running Home Assistant (Home Assistant OS, Debian, Ubuntu, RHEL, etc.)
- Docker or Podman installed
- Root/sudo access
- Basic command-line knowledge

## System Requirements

- **OS**: Debian 11+, Ubuntu 20.04+, RHEL 8+, Home Assistant OS
- **firewalld**: Version 0.9.0 or later
- **Docker**: Version 20.10+ or Podman 3.0+
- **Network**: Local network access for management

## Step 1: Install firewalld

### Debian/Ubuntu

```bash
sudo apt update
sudo apt install firewalld
```

### RHEL/CentOS/Fedora

```bash
sudo dnf install firewalld
```

### Home Assistant OS

firewalld is included in Home Assistant OS. Skip this step.

## Step 2: Enable and Start firewalld

```bash
# Enable at boot
sudo systemctl enable firewalld

# Start now
sudo systemctl start firewalld

# Verify
sudo firewall-cmd --state
```

Expected output: `running`

## Step 3: Backup Existing Configuration (if any)

```bash
sudo cp -r /etc/firewalld /etc/firewalld.backup.$(date +%Y%m%d)
```

## Step 3b: Install the Docker–firewalld Restart Hook (Required for Docker 24+)

When firewalld reloads or restarts, it recreates iptables chains from `direct.xml`. However,
Docker's **per-bridge rules** (MASQUERADE, per-interface routing) are added dynamically by the
Docker daemon—they are not stored in `direct.xml`. Without this step, a
`systemctl restart firewalld` at runtime will silently break Docker networking until Docker
itself is restarted.

Install the provided systemd unit to make Docker restart automatically whenever firewalld does:

```bash
# Copy the unit file
sudo cp systemd/docker-after-firewalld.service /etc/systemd/system/

# Reload systemd, enable and start
sudo systemctl daemon-reload
sudo systemctl enable --now docker-after-firewalld.service

# Verify
sudo systemctl status docker-after-firewalld.service
```

With this in place:
- `systemctl restart firewalld` → Docker restarts automatically (~10–15 s)
- All bridge network masquerade/routing rules are fully restored
- Containers remain reachable after any firewalld operation

**Note:** `direct.xml` still declares all Docker filter chains so firewalld creates them
correctly on reload; the systemd hook then triggers Docker to re-add its per-bridge rules on
top. Both pieces are required for full robustness.

## Step 4: Deploy Base Configuration

### Option A: Using curl (recommended)

```bash
cd /etc/firewalld

# Download direct.xml
sudo curl -O https://raw.githubusercontent.com/jordanauge/homeassistant-firewalld-config/main/direct.xml

# Download zones
sudo mkdir -p zones
cd zones
sudo curl -O https://raw.githubusercontent.com/jordanauge/homeassistant-firewalld-config/main/zones/public.xml
sudo curl -O https://raw.githubusercontent.com/jordanauge/homeassistant-firewalld-config/main/zones/docker.xml
sudo curl -O https://raw.githubusercontent.com/jordanauge/homeassistant-firewalld-config/main/zones/trusted.xml
```

### Option B: Manual copy

1. Download files from GitHub
2. Copy to `/etc/firewalld/`
3. Set permissions: `sudo chmod 644 /etc/firewalld/*.xml`

## Step 5: Customize for Your Network

Edit `/etc/firewalld/direct.xml` and replace:

- `192.168.1.0/24` → Your local network
- `172.30.32.0/23` → Your Docker network (check with `docker network inspect hassio`)

```bash
sudo nano /etc/firewalld/direct.xml
```

Find your Docker network:

```bash
docker network inspect hassio | grep Subnet
# or
docker network inspect bridge | grep Subnet
```

## Step 6: Add Your Services

See [SERVICES.md](SERVICES.md) for detailed instructions.

Quick example for Home Assistant (port 8123):

```bash
sudo nano /etc/firewalld/direct.xml
```

Add before the "Log and block" section:

```xml
<!-- Home Assistant on port 8123 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j LOG --log-prefix "HA_RATE_LIMIT: "
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j DROP
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

## Step 7: Test Configuration (Safe Mode)

Use `--timeout` to auto-revert after 5 minutes if something goes wrong:

```bash
sudo firewall-cmd --timeout=300 --reload
```

**Important**: Within 5 minutes, test your services. If working, make it permanent:

```bash
sudo firewall-cmd --reload
```

## Step 8: Verify Configuration

### Check zones

```bash
sudo firewall-cmd --list-all-zones
```

Expected zones: `public`, `docker`, `trusted`

### Check NAT rules

```bash
sudo iptables -t nat -L DOCKER-BLOCK -n -v
```

Should see your service rules.

### Test access

From your local network:

```bash
curl http://YOUR_SERVER:8123
```

Should work (if you added HA rules).

From outside your network (use mobile data or external server):

```bash
curl http://YOUR_PUBLIC_IP:8123
```

Should timeout or be blocked.

### Monitor logs

```bash
sudo journalctl -f | grep DOCKER
```

You should see `DOCKER_EXTERNAL_BLOCKED` for external attempts.

## Step 9: Make Persistent

Configuration is automatically persistent. Reboot to verify:

```bash
sudo reboot
```

After reboot:

```bash
sudo firewall-cmd --state
sudo firewall-cmd --list-all-zones
```

## Troubleshooting

### firewalld won't start

```bash
# Check status
sudo systemctl status firewalld

# Check logs
sudo journalctl -u firewalld -n 50

# Common fix: remove conflicting backend
sudo apt remove ufw iptables-persistent
```

### Services not accessible after reload

1. Check rule syntax: `sudo firewall-cmd --check-config`
2. Verify source network: `ip addr show`
3. Check Docker is running: `docker ps`
4. Temporarily disable to test: `sudo systemctl stop firewalld`

### Docker containers lose network after firewalld restart

**Symptom:** After `systemctl restart firewalld` or `firewall-cmd --reload`, Docker containers
lose internet access. New `docker network create` commands fail with
`No chain/target/match by that name`.

**Cause (Docker 24+):** Docker uses several filter chains (`DOCKER-FORWARD`, `DOCKER-BRIDGE`,
`DOCKER-CT`, etc.) that are added dynamically by the daemon. If they are not declared in
`direct.xml`, firewalld wipes them on reload and Docker can't recover without a restart.

**Fix:**
1. Verify `direct.xml` contains all filter chain declarations (included in this repo's version)
2. Install `systemd/docker-after-firewalld.service` (see Step 3b)
3. Immediate recovery without restarting Docker:

```bash
# Recreate missing chains manually (Docker 24+ chain set)
docker run --rm --privileged --pid=host alpine \
  nsenter -t 1 -m -n -- sh -c '
    /usr/sbin/iptables-nft -t filter -N DOCKER-FORWARD 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -N DOCKER-BRIDGE 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -N DOCKER-CT 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -N DOCKER-ISOLATION-STAGE-1 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -N DOCKER-ISOLATION-STAGE-2 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -N DOCKER-USER 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -I FORWARD 1 -j DOCKER-FORWARD 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -I FORWARD 2 -j DOCKER-USER 2>/dev/null; true
    /usr/sbin/iptables-nft -t nat -N DOCKER 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-ISOLATION-STAGE-1 -j RETURN 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-USER -j RETURN 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-FORWARD -j DOCKER-ISOLATION-STAGE-1 2>/dev/null; true
    /usr/sbin/iptables-nft -t filter -A DOCKER-FORWARD -j DOCKER-BRIDGE 2>/dev/null; true
  '
# Then recreate any lost custom networks and restart affected containers
```

**Unrelated network mismatch:** If your Docker network doesn't match `172.30.32.0/23`, check
and update in `direct.xml`:

```bash
docker network inspect hassio | grep Subnet
```

### Cannot SSH after firewalld enable

Add your IP to trusted zone temporarily:

```bash
sudo firewall-cmd --zone=trusted --add-source=YOUR_IP
sudo firewall-cmd --runtime-to-permanent
```

## Migration from Existing Firewall

### From ufw

```bash
# Disable ufw
sudo ufw disable
sudo systemctl disable ufw

# Install firewalld
sudo apt install firewalld

# Continue with Step 2
```

### From iptables-persistent

```bash
# Backup iptables rules
sudo iptables-save > ~/iptables.backup

# Remove iptables-persistent
sudo apt remove iptables-persistent

# Install firewalld
sudo apt install firewalld

# Continue with Step 2
```

## Post-Installation Checklist

- [ ] firewalld running: `sudo firewall-cmd --state`
- [ ] Zones configured: `sudo firewall-cmd --list-all-zones`
- [ ] NAT rules loaded: `sudo iptables -t nat -L DOCKER-BLOCK -n`
- [ ] Services accessible from local network
- [ ] Services blocked from internet
- [ ] Logs showing blocked attempts
- [ ] Configuration persists after reboot
- [ ] Backup created

## Next Steps

1. **Add more services** - See [SERVICES.md](SERVICES.md)
2. **Configure trusted devices** - Edit `zones/trusted.xml`
3. **Set up monitoring** - See [ADVANCED.md](ADVANCED.md#logging-and-monitoring)
4. **Automate management** - Consider [Firewall Manager UI](https://github.com/jordanauge/homeassistant-firewall-manager)

## Getting Help

- [Troubleshooting Guide](TROUBLESHOOTING.md)
- [GitHub Issues](https://github.com/jordanauge/homeassistant-firewalld-config/issues)
- [GitHub Discussions](https://github.com/jordanauge/homeassistant-firewalld-config/discussions)

## Security Notes

- **Test first**: Always use `--timeout` for testing
- **Backup**: Keep configuration backups
- **Monitor**: Check logs regularly
- **Update**: Keep firewalld updated
- **Review**: Audit rules quarterly
