# firewalld Configuration for Docker & Home Assistant

Secure firewalld configuration for Docker containers with Home Assistant, providing zone-based security and source IP filtering.

---

## ⚠️ Project Status & Disclaimer

**This project was released early** to engage the community in discussion and encourage feedback on the approach to securing Docker containers with firewalld. 

**Current State:**
- ✅ Core architecture tested and documented
- ✅ Works reliably for home and cloud deployments
- ⚠️ Management UI in development (separate repository, coming soon)
- ⚠️ Limited testing on Home Assistant OS specifically

**Known Limitations:**
- Manual XML editing required (no UI yet)
- Assumes familiarity with iptables/firewalld concepts
- May require adaptation for specific network setups

**We welcome:**
- Feedback on the architectural approach
- Reports of edge cases or failure scenarios
- Suggestions for improved usability
- Contributions to documentation

**Not intended for:** Production use on critical infrastructure without thorough testing in your specific environment.

---

## Overview

This repository provides a firewalld configuration that allows firewalld and Docker to coexist by intercepting traffic in the NAT table before Docker processes it. This enables:

- ✅ Zone-based security with source IP filtering
- ✅ Default-deny posture (only whitelisted sources can access published ports)
- ✅ Fail-safe operation (rules persist even if firewalld stops)
- ✅ Order-independent startup (Docker and firewalld can restart in any order)
- ✅ Example service definitions for common Home Assistant add-ons
- ✅ Support for both home (behind NAT) and cloud (VPS) deployments

⚠️ **Important:** This system involves **concurrency** between firewalld and Docker. The iptables rules loaded by firewalld persist in the Linux kernel independently of either daemon. See [docs/SECURITY-MODES.md](docs/SECURITY-MODES.md) for detailed explanation.

⚠️ **Critical Security Note:** See [docs/FAILURE-MODES.md](docs/FAILURE-MODES.md) for analysis of what happens if firewalld fails to start (not just restart). For cloud/VPS deployments, **iptables-persistent is strongly recommended** as a fail-safe layer.

## Quick Start

### Step 1: Choose Your Security Mode

**🟢 Standard Mode (Recommended)**
- ✅ Default-deny with fail-safe
- ✅ Explicit service allow-list
- ✅ Production-ready
- 📝 Must list each service in direct.xml

**🔵 Ultra-Reliable Mode (Critical Infrastructure)**
- ✅ Critical services persist always
- ✅ Graceful degradation during failure
- ⚠️ Non-critical services may be offline
- 📝 Best for security systems, remote locations

**🟡 Minimal Mode (Learning Only)**
- ✅ Simple configuration
- ❌ NO fail-safe if firewalld stops
- ⚠️ NOT for production

📘 See [docs/SECURITY-MODES.md](docs/SECURITY-MODES.md) for detailed comparison and failure mode analysis.

### Step 2: Installation (Standard Mode)

```bash
# Backup existing configuration
sudo cp -r /etc/firewalld /etc/firewalld.backup

# Clone repository
git clone https://github.com/jordanauge/homeassistant-firewalld-config
cd homeassistant-firewalld-config

# IMPORTANT: Customize network range
nano firewalld/direct.xml
# Replace LOCAL_NETWORK/24 with your actual network (e.g., 192.168.1.0/24 for home)
# or VPN_SUBNET/24 with your VPN range (e.g., 10.8.0.0/24 for cloud)

# Choose deployment template
# For HOME (behind NAT router):
cp examples/zones/trusted-home.xml firewalld/zones/trusted.xml
nano firewalld/zones/trusted.xml  # Set your local network range

# For CLOUD (VPS/seedbox with public IP):
cp examples/zones/trusted-cloud.xml firewalld/zones/trusted.xml
nano firewalld/zones/trusted.xml  # Set your VPN subnet

# Install (single folder copy)
sudo cp -r firewalld/* /etc/firewalld/

# Reload
sudo firewall-cmd --reload

# Verify
sudo firewall-cmd --list-all-zones
sudo iptables -t nat -L DOCKER-BLOCK -n -v
```

## How It Works

**Critical Understanding: Rule Persistence**

⚠️ **Essential security concept:** This solution works because iptables rules are loaded into the **Linux kernel's netfilter subsystem** and persist independently of the firewalld daemon:

```text
Normal operation:
1. firewalld reads direct.xml
2. Generates iptables commands
3. Loads rules into kernel netfilter
4. Kernel enforces rules (firewalld not involved in packet processing)

When firewalld stops (updates, crashes, etc.):
- direct.xml rules → PERSIST (treated as "permanent" by firewalld)
- zones/*.xml rules → REMOVED (actively cleaned up by firewalld)
- Your security remains intact until reboot or explicit iptables flush
```

**This is why the default-deny DROP rule matters** - it persists even when firewalld fails.

### NAT Table Interception

Instead of fighting Docker's automatic iptables rules, this configuration intercepts traffic **before** Docker sees it by using a custom chain in the NAT table's PREROUTING:

```
Packet Flow:
1. Packet arrives at published port (e.g., :8123)
   ↓
2. NAT PREROUTING → DOCKER-BLOCK chain
   ├─ Check source IP (-s LOCAL_NETWORK/24)
   ├─ If match: -j DOCKER (pass to Docker's NAT)
   └─ If no match: -j DROP (reject)
   ↓
3. Docker's DOCKER chain (only if allowed)
   └─ DNAT to container IP
   ↓
4. Container receives traffic
```

**Benefits:**
- ✅ Docker manages its own iptables rules without interference
- ✅ firewalld controls which source IPs can access containers
- ✅ Works regardless of Docker/firewalld restart order
- ✅ No modifications to Docker's networking required

### Technical Deep Dive: The DOCKER-BLOCK Chain

**The Problem:** Docker and firewalld don't play well together because Docker automatically creates iptables rules that run **before** firewalld's zone rules. Publishing a port with `-p 8123:8123` makes it accessible from **anywhere**, bypassing firewalld zones completely.

**Why Traditional Solutions Fail:**

| Approach | Why It Doesn't Work |
|----------|-------------------|
| Disable Docker iptables (`"iptables": false`) | ❌ Breaks Docker networking completely |
| Use DOCKER-USER chain | ⚠️ Conflicts with firewalld management |
| Bind to localhost only | ❌ Requires reverse proxy for all services |
| Use firewalld zones | ❌ Docker NAT happens before zone filtering |

**Our Solution:** Custom `DOCKER-BLOCK` chain in the NAT table

```xml
<!-- 1. Create custom chain -->
<chain ipv="ipv4" table="nat" chain="DOCKER-BLOCK"/>

<!-- 2. Intercept traffic BEFORE Docker (priority=0 is critical) -->
<rule ipv="ipv4" table="nat" chain="PREROUTING" priority="0">
  -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
</rule>

<!-- 3. Allow specific sources for each service -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp --dport 8123 -j DOCKER
</rule>

<!-- 4. Drop everything else (default-deny) -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="999">
  -j DROP
</rule>
```

**Why priority="0" is Critical:**
- Docker's automatic rules have higher priority numbers (run later)
- Our rule at priority 0 **runs first** in PREROUTING
- We intercept traffic before Docker's NAT rules process it
- If source IP matches → pass to Docker (`-j DOCKER`)
- If no match → eventually hits DROP rule

**Complete Packet Flow:**
```
1. External packet arrives → eth0:8123
2. NAT PREROUTING (priority 0) → DOCKER-BLOCK
3. Check: Is source from LOCAL_NETWORK/24?
   ├─ YES → Jump to DOCKER chain
   │         └─ Docker's automatic DNAT to 172.30.x.x:8123
   │         └─ Container receives packet
   └─ NO → Continue to next rule
           └─ Hit DROP rule (priority 999)
           └─ Packet dropped
```

**Why Not Use firewalld Zones?**

firewalld zones work great for **host services** (SSH, Apache, etc.), but Docker's NAT happens in PREROUTING **before** zone filtering in the FORWARD chain:

```
Docker packet flow:
1. Packet arrives → eth0:8123
2. Docker NAT in PREROUTING → DNAT to 172.30.x.x
3. Routing decision (now destined for docker0 network)
4. FORWARD chain → Zone rules check HERE
   └─ But destination is now 172.30.x.x, not :8123
   └─ Zone rules don't match correctly
```

By using DOCKER-BLOCK in PREROUTING with priority 0, we filter **before** Docker's NAT, while the source IP is still intact.

**📘 For detailed documentation:** See [`docs/DOCKER-BLOCK-EXPLAINED.md`](docs/DOCKER-BLOCK-EXPLAINED.md) for comprehensive explanation including troubleshooting, IPv6 support, and advanced rate limiting examples.

### Repository Structure

```
homeassistant-firewalld-config/
├── README.md
├── LICENSE (GPLv3)
├── CHANGELOG.md
├── examples/
│   ├── README.md                 # Deployment guide
│   └── zones/
│       ├── trusted-home.xml      # Template for home deployment
│       └── trusted-cloud.xml     # Template for cloud deployment
├── firewalld/                    # ← Copy this entire folder to /etc/firewalld/
│   ├── direct.xml                # NAT interception rules (CUSTOMIZE THIS!)
│   ├── services/                 # DEFAULT: Only Home Assistant
│   │   └── homeassistant.xml     # Minimal default configuration
│   ├── zones/                    # Zone configurations
│   │   ├── docker.xml            # Docker bridge networks
│   │   ├── public.xml            # Host interface (SSH only)
│   │   └── trusted.xml           # Trusted sources (customize from examples/)
│   └── policies/                 # Network policies
└── firewall-manager/             # 🆕 Web UI for service management
    └── services/                 # 📚 Service library (30+ services)
        ├── README.md             # Metadata structure documentation
        ├── homeassistant.xml     # Core HA (port 8123)
        ├── mqtt.xml              # MQTT broker
        ├── zigbee2mqtt.xml       # Zigbee bridge
        ├── nodered.xml           # Automation flows
        ├── esphome.xml           # ESP device management
        ├── grafana.xml           # Dashboards
        ├── wireguard.xml         # VPN tunnel (recommended!)
        ├── ssh.xml               # Shell access
        ├── mariadb.xml           # SQL database
        ├── frigate.xml           # Camera NVR
        ├── sonarr.xml            # TV automation
        ├── radarr.xml            # Movie automation
        └── ... (30 total)        # See firewall-manager/services/README.md
        ├── docker-forwarding.xml # Allow containers → Internet
        └── allow-host-ipv6.xml   # IPv6 support
```

**Installation:** Copy the entire `firewalld/` folder to `/etc/firewalld/` with one command:
```bash
sudo cp -r firewalld/* /etc/firewalld/
```

### Container Communication

This firewall configuration focuses on **external access control** (who can reach published container ports from outside). It does **NOT** interfere with Docker's internal networking.

**What Docker Manages (Unchanged):**
- ✅ Container-to-container on same Docker network
- ✅ Container-to-Internet via NAT
- ✅ DNS resolution between containers
- ✅ Network isolation between different Docker networks

**What This Firewall Controls:**
- ✅ External → Container (via source IP filtering in DOCKER-BLOCK)
- ✅ Host → Container (allowed by default)

**Example: Home Assistant accessing internal services**

```yaml
# docker-compose.yml
services:
  homeassistant:
    networks:
      - internal
    environment:
      # Access by container name, not IP
      DB_HOST: postgres
      MQTT_HOST: mqtt
  
  postgres:
    ports:
      # Bind to localhost only - NOT network-accessible
      - "127.0.0.1:5432:5432"
    networks:
      - internal
  
  mqtt:
    networks:
      - internal
    # No ports: published - internal only

networks:
  internal:
    driver: bridge
```

**Result:**
- ✅ Home Assistant → PostgreSQL: Works (same Docker network)
- ✅ Home Assistant → MQTT: Works (same Docker network)
- ✅ Host → PostgreSQL via 127.0.0.1:5432: Works (localhost binding)
- ❌ External → PostgreSQL: Blocked (not in direct.xml + DROP rule)
- ❌ External → MQTT: Blocked (no published port)

---

## Network Access Matrix

This table shows which network sources can access which types of services:

| Network Source | Critical Services | Public Services | Internal Services | Management | Notes |
|----------------|-------------------|-----------------|-------------------|------------|-------|
| **Trusted Zone** | ✅ Full | ✅ Full | ✅ Full | ✅ Full | VPN or local network (configured in zones/trusted.xml) |
| **Filtered Internet** | ✅ Via direct.xml | ✅ Via direct.xml | ❌ Blocked | ❌ Blocked | Must match -s filter in rules |
| **Other Internet** | ❌ DROP | ❌ DROP | ❌ DROP | ❌ DROP | Default-deny with DROP rule |
| **Docker (Same Net)** | ✅ Container-to-container for all categories | Docker manages internally |
| **Docker (Diff Net)** | ❌ Isolated for all categories | Docker network isolation |
| **Localhost** | ✅ If bound to 127.0.0.1 | Recommended for databases |

### Service Categories Explained

**Critical Services:** Essential Home Assistant functionality
- Examples: Home Assistant UI (8123), MQTT broker (1883)
- Note: Only Home Assistant is enabled by default

**Public Services:** May be exposed to internet with proper security
- Examples: Media servers, download managers, RSS readers
- Note: All commented out by default - use Home Assistant Ingress when possible

**Internal Services:** Should NEVER be network-accessible
- Examples: Databases (PostgreSQL, MySQL, Redis), internal APIs
- Recommendation: Docker networks only, or bind to 127.0.0.1

**Management Services:** Full system control - requires highest security
- Examples: Docker management, monitoring dashboards, reverse proxy admin panels
- Recommendation: VPN-only access, never exposed to internet

### Key Principles

1. **Trusted Zone = Full Access**
   - For HOME deployments: Add your local network (e.g., 192.168.1.0/24)
   - For CLOUD deployments: Add only your VPN subnet (e.g., 10.8.0.0/24)
   - Use VPN even for home if you need remote access

2. **Internet Access = Explicit Whitelist**
   - Only services in `direct.xml` with matching source IP (-s flag)
   - Default DROP rule catches everything else

3. **Internal Services = Never in direct.xml**
   - Use Docker networks for container-to-container
   - Bind to 127.0.0.1 for host access only

4. **Management = VPN Only**
   - Never expose Docker management, monitoring, or admin panels to internet
   - Even on home network, consider VPN for added security

---

## Service Configuration

### Enabled by Default

Only **Home Assistant** (port 8123) is enabled by default in `firewalld/direct.xml`:

```xml
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

**You must replace `LOCAL_NETWORK/24`** with your actual network range.

### Example Services (Commented Out)

All other services are provided as **commented examples** in `direct.xml`. This includes:

**Critical Services:**
- MQTT broker (1883/tcp) - Only enable if you have external MQTT clients

**Public Services:**
- Media server (example port 8096/tcp)
- Cloud storage (example port 8084/tcp)

**Monitoring:**
- Metrics dashboard (example port 3001/tcp)

**To enable a service:**
1. Edit `firewalld/direct.xml`
2. Find the commented rule
3. Uncomment it
4. Customize the source IP filter (-s flag)
5. Reload: `sudo firewall-cmd --reload`

**Important:** The specific services and ports in the commented examples are for reference. Adapt them to your actual deployment.

### Home Assistant Ingress Recommendation

**Instead of exposing ports directly**, use Home Assistant's Ingress feature when available:

**Benefits:**
- ✅ Single sign-on with Home Assistant authentication
- ✅ HTTPS termination handled by HA
- ✅ No firewall rules needed
- ✅ Centralized access control
- ✅ Works from anywhere HA is accessible

**Available for:** Many add-ons support Ingress (Zigbee2MQTT, ESPHome, Node-RED, and community add-ons)

**When to expose ports directly:**
- Service doesn't support Ingress
- Need access from non-HA clients (e.g., mobile apps connecting to MQTT)
- API integrations from external systems

---

## 🆕 Service Library (Firewall Manager)

### Overview

The `firewall-manager/services/` directory contains **30+ pre-configured service definitions** with embedded security metadata. These are templates that can be used by the Firewall Manager web UI (coming soon) or manually copied to `/etc/firewalld/services/`.

**Key Features:**
- 📚 **30+ Services** - Home Assistant add-ons and common self-hosted apps
- 🔒 **Security Metadata** - Use cases, risks, recommendations for each service
- 🏷️ **Categorized** - Critical, automation, monitoring, network, database, media, security, development, backup
- 📝 **Comprehensive Documentation** - Each XML includes security notes and alternatives
- 🎯 **Deployment-Specific** - Separate recommendations for home vs cloud deployments

### Available Services

**Core Services (19):**
- homeassistant, mqtt, zigbee2mqtt, nodered, esphome
- grafana, influxdb, prometheus, duplicati
- wireguard (VPN - recommended!), ssh
- mariadb, postgresql
- nextcloud, frigate
- zwave-js-ui, adguard
- portainer, vscode

**Media Services (11):**
- sonarr, radarr, prowlarr, transmission
- ombi, flood, flexget, ttrss
- doods, flaresolverr, postgresql-container

**📖 Full Documentation:** See [`firewall-manager/services/README.md`](firewall-manager/services/README.md) for:
- Metadata structure (categories, criticality levels, security recommendations)
- How to add new services
- Security best practices by service type
- UI workflow (when implemented)

### Using Service Templates

**Method 1: Manual Copy (Current)**

1. **Browse the library:**
   ```bash
   ls firewall-manager/services/
   # Lists all 30 available service XMLs
   ```

2. **Review security metadata:**
   ```bash
   cat firewall-manager/services/mqtt.xml
   # Read the embedded metadata in XML comments
   ```

3. **Copy to firewalld:**
   ```bash
   sudo cp firewall-manager/services/mqtt.xml /etc/firewalld/services/
   sudo firewall-cmd --reload
   ```

4. **Enable in zone or direct.xml:**
   ```bash
   # Option A: Add to trusted zone
   sudo firewall-cmd --zone=trusted --add-service=mqtt --permanent
   
   # Option B: Add to direct.xml with source IP filter (recommended)
   sudo nano /etc/firewalld/direct.xml
   # Add rule: -s 192.168.1.0/24 -p tcp --dport 1883 -j DOCKER
   sudo firewall-cmd --reload
   ```

**Method 2: Firewall Manager UI (Coming Soon)**

The web UI will provide:
1. **Search & Browse** - Find services by name, category, or use case
2. **Security Analysis** - View risk assessment and recommendations
3. **One-Click Install** - Copy XML to `/etc/firewalld/services/`
4. **Template Generator** - Create new service definitions from template
5. **Deployment Wizard** - Different recommendations for home vs cloud

### Security Levels

Services are categorized by risk level:

| Level | Examples | Exposure Recommendation |
|-------|----------|-------------------------|
| 🔴 **Critical** | homeassistant | Ingress/VPN only |
| 🟠 **High** | ssh, nodered, portainer, zwave-js-ui | VPN only, never Internet |
| 🟡 **Medium** | mqtt, grafana, frigate | Ingress/VPN preferred |
| 🟢 **Low** | grafana (with auth), media servers | Can expose with hardening |

**Never Expose to Internet:**
- ❌ Databases (mariadb, postgresql, influxdb)
- ❌ Development tools (vscode, portainer)
- ❌ Services without auth (prometheus, doods, flaresolverr)
- ❌ Internal APIs and proxies

**VPN Recommended:**
- 🔐 WireGuard (`wireguard.xml`) - Use this for secure remote access!
- Configure once, access everything securely

---

## Zones Configuration

This configuration uses **3 zones** (sufficient for most deployments):

| Zone | Purpose | Default Policy | Used By | Can Be Extended |
|------|---------|----------------|---------|-----------------|
| **public** | Host's interface | DROP (SSH only) | Host network interface | Yes - add services as needed |
| **docker** | Docker networks | ACCEPT | docker0, hassio bridges | Yes - add custom networks |
| **trusted** | Trusted sources | ACCEPT | Optional IPs/subnets | Yes - add VPN, remote IPs |

**Why only 3 zones?**
- Keeps configuration simple and maintainable
- All Docker port access control is via `direct.xml` source filtering
- Additional zones can be added for more complex scenarios (e.g., DMZ, guest network)

**Default zones (unused):** `internal`, `home`, `block`, `drop`, `dmz`, `external`, `work`, `nm-shared` are not configured by default but can be added if needed.

---

## Deployment Types

### Home Deployment (Behind NAT Router)

**Scenario:** Home Assistant on local network (192.168.x.x, 10.x.x.x) behind residential router

**Security Model:**
- Router provides first layer of firewall (NAT)
- Trust local network devices
- Optional: VPN for remote access

**Setup:**
```bash
# Copy home template
cp examples/zones/trusted-home.xml firewalld/zones/trusted.xml

# Edit to set your network
nano firewalld/zones/trusted.xml
# Set: <source address="192.168.1.0/24"/> (your actual range)

# Edit direct.xml
nano firewalld/direct.xml
# Replace LOCAL_NETWORK/24 with 192.168.1.0/24 (your actual range)
```

**Result:** All services accessible from your local network only.

### Cloud Deployment (VPS/Seedbox)

**Scenario:** Home Assistant on cloud VPS or remote seedbox with public IP

**Security Model:**
- Zero-trust: No local network to trust
- VPN required for all access
- Minimal services enabled

**Setup:**
```bash
# Copy cloud template
cp examples/zones/trusted-cloud.xml firewalld/zones/trusted.xml

# Edit to set your VPN subnet
nano firewalld/zones/trusted.xml
# Set: <source address="10.8.0.0/24"/> (your VPN range)

# Edit direct.xml
nano firewalld/direct.xml
# Replace LOCAL_NETWORK/24 with 10.8.0.0/24 (your VPN subnet)

# Verify only critical services are enabled
nano firewalld/direct.xml
# Only Home Assistant (8123) should be uncommented
```

**Result:** Services only accessible via VPN connection.

**VPN Setup:** You must configure VPN (WireGuard recommended) separately. Add the VPN subnet to `zones/trusted.xml` and use it in `direct.xml` source filters.

---

## Customization

### 1. Change Network Range (REQUIRED)

Edit `firewalld/direct.xml` and replace **all** instances of the placeholder:

```bash
nano /etc/firewalld/direct.xml
```

**Find:**
```
-s LOCAL_NETWORK/24
```

**Replace with your network:**
- Home example: `-s 192.168.1.0/24`
- VPN example: `-s 10.8.0.0/24`
- Office example: `-s 172.16.0.0/16`

### 2. Enable Additional Services

Uncomment service rules in `firewalld/direct.xml`:

```xml
<!-- Example: Enable MQTT broker -->
<!-- Remove this line to uncomment:
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 1883 -j DOCKER
</rule>
-->
```

Becomes:
```xml
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 1883 -j DOCKER
</rule>
```

### 3. Add Custom Service

Create service definition in `services/myservice.xml`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<service>
  <short>My Service</short>
  <description>Custom service description</description>
  <port port="9999" protocol="tcp"/>
</service>
```

Add rule to `direct.xml`:

```xml
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 9999 -j DOCKER
</rule>
```

Reload: `sudo firewall-cmd --reload`

---

## Testing

Verify installation:

```bash
# Check zones
sudo firewall-cmd --list-all-zones

# Check NAT rules
sudo iptables -t nat -L DOCKER-BLOCK -n -v

# Test access from allowed network
curl http://YOUR_SERVER_IP:8123
# Should return Home Assistant login page

# Test blocking from outside (if applicable)
# Should timeout if not from allowed source
```

---

## Troubleshooting

### Cannot Access Home Assistant

**Check 1: Verify source IP**
```bash
ip addr show
# Your IP must be within the range specified in -s flag
```

**Check 2: Verify rules loaded**
```bash
sudo iptables -t nat -L DOCKER-BLOCK -n -v
# Should show rules with your network range
```

**Check 3: Verify Docker published port**
```bash
docker ps | grep 8123
# Should show port mapping
```

**Check 4: Check logs**
```bash
sudo journalctl -u firewalld -f
```

### Changes Not Applied

```bash
# Reload firewalld
sudo firewall-cmd --reload

# Verify reload succeeded
sudo firewall-cmd --state
```

### Locked Out via SSH

**Prevention:** Always test with timeout first:
```bash
sudo firewall-cmd --add-service=ssh --timeout=5m
# Test SSH connection in new terminal
sudo firewall-cmd --runtime-to-permanent  # If working
```

**Recovery:** Use console access (physical, IPMI, cloud provider console) to restore `/etc/firewalld/zones/public.xml` from backup.

---

## Security Recommendations

### ✅ Essential Security Hardening (CRITICAL for Cloud/VPS)

#### 1. IPv6 Protection - CRITICAL

**Why:** If you only configure IPv4, IPv6 traffic bypasses your firewall completely.

**Attack:**
```bash
curl http://your-ip:9000  # ❌ Blocked by firewall
curl -6 http://[your-ipv6]:9000  # ✅ Bypasses firewall!
```

**Status:** ✅ IPv6 rules included in `firewalld/direct.xml`

**Verification:**
```bash
sudo ip6tables -t nat -L DOCKER-BLOCK -n -v
```

**OR disable IPv6** if not needed:
```bash
sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1
echo "net.ipv6.conf.all.disable_ipv6 = 1" | sudo tee -a /etc/sysctl.conf
```

**Test:** Run `tests/security/test-ipv6-bypass.sh`

#### 2. fail2ban Integration - CRITICAL

**Why:** Static firewall allows unlimited authentication attempts.

**Without fail2ban:**
- Attacker: 180 SSH attempts/hour (3/min rate limit)
- Attacker: Unlimited HA API token guessing
- Result: Eventually guess credentials

**With fail2ban:**
- Attacker: 5 failed attempts → IP banned for 1 hour
- Attack stopped after 5 attempts

**Installation:**
```bash
# Install fail2ban
sudo apt-get install fail2ban

# Deploy jails
sudo cp examples/fail2ban/jail.d/*.conf /etc/fail2ban/jail.d/
sudo cp examples/fail2ban/filter.d/*.conf /etc/fail2ban/filter.d/
sudo systemctl restart fail2ban

# Verify
sudo fail2ban-client status homeassistant
```

**Documentation:** See [examples/fail2ban/README.md](examples/fail2ban/README.md)

**Jails included:**
- `homeassistant` - Protects HA authentication (5 attempts = 1 hour ban)
- `sshd` - Protects SSH (3 attempts = 24 hour ban)
- `docker-block` - Bans port scanners (10 blocks = 4 hour ban)

#### 3. Bootstrap Protection (iptables-persistent) - CRITICAL for Cloud/VPS

**Why:** If firewalld fails to start at boot, you have ZERO protection.

**Scenario:**
```
System boots → firewalld fails → Docker starts → All ports exposed → VULNERABLE
```

**Defense in Depth:**
```
Layer 1: iptables-persistent (minimal, loads first, high reliability)
Layer 2: firewalld (full config, management interface)
```

**Installation:**
```bash
# Install
sudo apt-get install iptables-persistent

# Customize and deploy
cd examples/iptables-persistent/
# Edit rules.v4 and rules.v6 with your network range
sudo cp rules.v4 /etc/iptables/rules.v4
sudo cp rules.v6 /etc/iptables/rules.v6
sudo systemctl enable netfilter-persistent
sudo systemctl start netfilter-persistent
```

**Documentation:** See [examples/iptables-persistent/README.md](examples/iptables-persistent/README.md)

**Test:** Run `tests/security/test-boot-failure.sh`

#### 4. Security Testing - Required

**Verify your configuration:**

```bash
cd tests/security/

# Test IPv6 protection
sudo ./test-ipv6-bypass.sh

# Test bootstrap protection
sudo ./test-boot-failure.sh

# Run all tests
sudo ./run-all-tests.sh
```

**Documentation:** See [tests/security/README.md](tests/security/README.md)

**Tests included:**
- `test-ipv6-bypass.sh` - Verifies IPv6 rules mirror IPv4
- `test-boot-failure.sh` - Simulates firewalld failure
- `test-rate-limiting.sh` - Verifies connection limits
- `test-logging.sh` - Verifies LOG rules active

### 📊 Security Summary by Deployment Type

| Security Feature | Home LAN | Cloud/VPS | Critical Systems |
|-----------------|----------|-----------|------------------|
| IPv4 firewall (direct.xml) | ✅ Required | ✅ Required | ✅ Required |
| IPv6 firewall (direct.xml) | ⚠️ Recommended | ✅ CRITICAL | ✅ CRITICAL |
| fail2ban | ⚠️ Optional | ✅ CRITICAL | ✅ CRITICAL |
| iptables-persistent | ⚠️ Optional | ✅ CRITICAL | ✅ CRITICAL |
| Security tests | ⚠️ Recommended | ✅ Required | ✅ Required |
| Rate limiting | ✅ Included | ✅ Included | ✅ Included |
| Logging (DROP) | ✅ Included | ✅ Included | ✅ Included |

**Home LAN:** Basic firewall sufficient (behind router firewall)  
**Cloud/VPS:** ALL security features required (direct internet exposure)  
**Critical:** Above + VPN-only access, 2FA, audit logging, monitoring, IDS

**For complete security analysis:** See [SECURITY-REVIEW.md](SECURITY-REVIEW.md) (600+ lines, comprehensive threat model)

### ✅ Best Practices

1. **Use VPN for remote access**
   - WireGuard recommended (modern, fast, secure)
   - Add VPN subnet to trusted zone
   - Use VPN range in direct.xml source filters

2. **Keep internal services internal**
   - Databases: Use Docker networks or bind to 127.0.0.1 only
   - Internal APIs: No published ports, Docker networks only
   - Never add databases to direct.xml

3. **Use Home Assistant Ingress**
   - Provides authentication, HTTPS, centralized access
   - Reduces attack surface (fewer open ports)
   - Simplifies configuration

4. **Logging is enabled by default**
   ```bash
   # View blocked attempts
   sudo journalctl -k | grep "DOCKER-BLOCK"
   
   # View fail2ban bans
   sudo fail2ban-client status homeassistant
   ```

5. **Regular updates**
   - Keep firewalld updated
   - Monitor security advisories  
   - Review and audit rules periodically
   - Re-run security tests after updates

6. **Monitor security posture**
   - Use the Firewall Manager UI Security Analysis tab
   - Check for configuration drift
   - Review banned IPs in fail2ban
   - Audit firewall logs weekly

### ❌ Avoid

1. **Don't use 0.0.0.0/0 as source**
   - Defeats the purpose of filtering
   - Exposes services to entire internet

2. **Don't expose databases**
   - PostgreSQL, MySQL, Redis should never be in direct.xml
   - Use Docker networks or localhost binding

3. **Don't expose management interfaces**
   - Docker management tools (Portainer, etc.)
   - Monitoring dashboards (Grafana, etc.)
   - Use VPN-only access

4. **Don't forget to customize placeholders**
   - Replace LOCAL_NETWORK/24 with your actual IPv4 range
   - Replace LOCAL_NETWORK_V6/64 with your actual IPv6 range
   - Replace VPN_SUBNET/24 with your actual VPN range

5. **Don't skip IPv6 rules**
   - If you configure IPv4 only, IPv6 bypasses firewall
   - Either mirror all rules for IPv6 OR disable IPv6 system-wide

6. **Don't skip fail2ban on public servers**
   - Rate limiting alone is insufficient
   - Brute force attacks eventually succeed
   - fail2ban stops attacks after few attempts

---

## Integration with Firewall Manager

This configuration works with the Firewall Manager web UI for easier management:

- Visual rule editing
- Safety checks (prevents lockout)
- Real-time testing
- Security dashboard

See the `firewall-manager/` directory in this repository.

---

## Future: Integration with Home Assistant OS

### Why This Should Be Part of Default Home Assistant OS

**Current Situation:**
Home Assistant OS users who want to expose services to the internet face a difficult choice:
1. **No firewall** → Expose all Docker ports to internet (insecure)
2. **Manual iptables** → Complex, error-prone, breaks on updates
3. **Tailscale/VPN only** → Limits legitimate use cases (webhooks, external integrations)

**The Gap:**
Home Assistant OS currently has **no built-in firewall solution** that:
- Works with Docker's port publishing
- Provides zone-based security
- Survives system updates
- Offers a user-friendly interface

**Why DOCKER-BLOCK Architecture Fits:**

1. **Zero Docker Modification:** Works with Home Assistant's existing Docker setup
2. **Update-Safe:** Configuration persists through OS updates
3. **Fail-Safe:** Rules survive daemon restarts/failures
4. **Gradual Adoption:** Can start with SSH-only, add services incrementally
5. **Home Assistant Integration:** Could integrate with:
   - Supervisor API for service discovery
   - Frontend for firewall management
   - Notifications for security events
   - Automations based on network zones

**Potential Integration Points:**

```yaml
# Example: Home Assistant configuration.yaml integration
firewall:
  mode: standard  # or minimal, ultra-reliable
  trusted_networks:
    - 192.168.1.0/24
  services:
    - name: homeassistant
      port: 8123
      protocol: tcp
      expose_to: trusted
    - name: zigbee2mqtt
      port: 8080
      protocol: tcp
      expose_to: trusted
  vpn:
    provider: wireguard
    subnet: 10.8.0.0/24
```

**Benefits for Home Assistant Community:**

1. **Security by Default:** New users get firewall protection out-of-the-box
2. **Reduced Support Burden:** Fewer "my HA is hacked" incidents
3. **Better VPS Story:** Makes cloud deployments actually secure
4. **Webhook Safety:** Can expose specific webhooks without opening everything
5. **Network Segmentation:** IoT devices can be isolated from management interface

**Implementation Complexity:** Low
- Core iptables rules: ~50 lines of XML
- No kernel modules required (netfilter already present)
- No new daemons (uses existing firewalld)
- Management UI: Already exists in this project

**Similar Precedents:**
- **pfSense/OPNsense:** Firewall as primary feature
- **Synology DSM:** Built-in firewall with GUI
- **QNAP QTS:** Integrated firewall for Docker containers

**This would position Home Assistant OS as a security-conscious platform**, not just a smart home hub.

### Community Discussion Welcome

We believe this functionality would benefit the entire Home Assistant community. If you agree (or have concerns), please:

- ⭐ Star this repository to show interest
- 💬 Join the discussion in [GitHub Discussions](#)
- 📝 Share your deployment scenario and requirements
- 🐛 Report any issues or edge cases you encounter

**Goal:** Demonstrate viability and gather feedback to potentially propose integration into Home Assistant OS core.

---

## License

This project is licensed under the **GNU General Public License v3.0** (GPLv3).

See [LICENSE](LICENSE) file for full terms.

**Summary:**
- ✅ Free to use, modify, and distribute
- ✅ Must disclose source code
- ✅ Must license derivatives under GPLv3
- ✅ State changes must be documented
- ❌ No warranty provided

---

## Additional Documentation

- **[docs/FAILURE-MODES.md](docs/FAILURE-MODES.md)** - Complete failure analysis including firewalld startup failure
- **[docs/SECURITY-MODES.md](docs/SECURITY-MODES.md)** - Detailed security mode comparison
- **[docs/DOCKER-BLOCK-EXPLAINED.md](docs/DOCKER-BLOCK-EXPLAINED.md)** - Technical deep dive
- **config/README.md** - Detailed network-to-service access matrix
- **firewall-manager/README.md** - Web UI documentation
- **Blog post:** [Securing Docker with firewalld](#) - Full explanation and rationale

---

## Version

**Version:** 1.0.0  
**Last Updated:** October 2025  
**Compatibility:** firewalld 1.0+, Docker 20.10+, Home Assistant OS/Container
