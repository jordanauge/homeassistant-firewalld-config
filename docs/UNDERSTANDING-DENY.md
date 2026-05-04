# Understanding Why You Got DENY from Untrusted Sources

## Your Question

"How do you explain I had a DENY when accessing services from untrusted URLs?"

## The Answer: Two Layers of Protection

You experienced **TWO SEPARATE** mechanisms blocking your access:

### Layer 1: DOCKER-BLOCK Chain (NAT Table)

**Location:** `direct.xml`

```xml
<!-- Only allows LOCAL_NETWORK/24 -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp --dport 8123 -j DOCKER
</rule>

<!-- Everything else hits this DROP -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="999">
  -j DROP
</rule>
```

**What happened:**
1. Packet arrives from untrusted IP (not in LOCAL_NETWORK/24)
2. PREROUTING → DOCKER-BLOCK chain
3. Check: Is source from LOCAL_NETWORK/24? **NO**
4. First rule doesn't match, continue to next rule
5. Hit DROP rule at priority 999
6. **Packet dropped in NAT table** (before even reaching FILTER table)

### Layer 2: Zone Rules (FILTER Table)

**Even if** Layer 1 didn't exist, you'd STILL be blocked by zones:

**Your zone configuration:**

```xml
<!-- zones/trusted.xml -->
<zone target="ACCEPT">
  <source address="VPN_SUBNET/24"/>  <!-- Only VPN allowed -->
</zone>

<!-- zones/public.xml -->
<zone target="DROP">
  <interface name="eth0"/>
  <service name="ssh"/>  <!-- ONLY SSH allowed -->
</zone>
```

**What would happen without Layer 1:**
1. Packet arrives from internet IP
2. NAT PREROUTING → DOCKER chain (Docker's DNAT)
3. Destination becomes container IP (172.30.x.x)
4. FILTER FORWARD chain
5. Check zones: Is source in trusted zone? **NO**
6. Check public zone: Is port 8123 allowed? **NO** (only SSH)
7. **Zone default policy: DROP**

## Why Two Layers?

### Defense in Depth

```
Internet → [NAT: DOCKER-BLOCK] → [FILTER: Zones] → Container
            ↑                       ↑
            Layer 1 blocks here     Layer 2 would block here
```

**Layer 1 (NAT DOCKER-BLOCK):**
- Blocks BEFORE Docker NAT
- Source IP filtering per service
- **Advantage:** Can allow different source ranges per port
  - Example: HA from home network, VPN from VPN subnet
- **Granular control**

**Layer 2 (FILTER Zones):**
- Blocks AFTER Docker NAT
- Interface/source-based filtering
- **Advantage:** Simpler management, applies to ALL traffic
- **Broad control**

### Example: Different Sources for Different Services

```xml
<!-- direct.xml -->

<!-- Home Assistant: Only local network -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
</rule>

<!-- Media server: Local network OR VPN -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s 192.168.1.0/24 -p tcp --dport 8096 -j DOCKER
</rule>
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s 10.8.0.0/24 -p tcp --dport 8096 -j DOCKER
</rule>

<!-- SSH: From anywhere (with fail2ban protection) -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -p tcp --dport 22 -j DOCKER
</rule>
```

**This level of granularity is IMPOSSIBLE with zones alone!**

Zones would give the same access to ALL services for a given source.

---

## Can We Create an Additional Chain Where Services Would Be Effective?

### Short Answer: Yes, but it won't help with Docker

### The Problem

firewalld services (like `--add-service=homeassistant`) work in **FILTER table**, specifically:
- INPUT chain (for host services)
- FORWARD chain (for routed traffic)

But Docker published ports need **NAT table** interception, which doesn't understand firewalld services.

### Why Services Don't Work in NAT

```
# This DOES work (host service):
firewall-cmd --zone=public --add-service=ssh

# Becomes:
iptables -A INPUT -p tcp --dport 22 -j ACCEPT  # FILTER table

# This DOESN'T work for Docker:
firewall-cmd --zone=public --add-service=homeassistant

# Would become:
iptables -A FORWARD -p tcp --dport 8123 -j ACCEPT  # FILTER table

# But Docker NAT happens BEFORE FORWARD:
# NAT PREROUTING (Docker rules) → FORWARD → OUTPUT
#         ↑
#    We need to intercept HERE, not in FORWARD
```

### Could We Create a "Service-Aware" Chain?

**Conceptually, yes:**

```xml
<!-- Hypothetical syntax (doesn't actually work) -->
<chain ipv="ipv4" table="nat" chain="DOCKER-SERVICES"/>

<rule ipv="ipv4" table="nat" chain="DOCKER-SERVICES" priority="0">
  -s LOCAL_NETWORK/24 -m service --service homeassistant -j DOCKER
</rule>
```

**Why this doesn't exist:**

1. **iptables/nftables limitation:** No `-m service` module in NAT table
2. **Service definitions are firewalld-specific:** iptables doesn't know about them
3. **NAT table is for DNAT/SNAT:** Not designed for complex filtering

### What You CAN Do: Rich Rules in Zones

**Rich rules work in FILTER table**, so they have the same limitation:

```bash
# This works for host services:
firewall-cmd --zone=public --add-rich-rule='
  rule family="ipv4" source address="192.168.1.0/24" service name="ssh" accept
'

# But for Docker containers, you'd need:
firewall-cmd --zone=public --add-rich-rule='
  rule family="ipv4" source address="192.168.1.0/24" 
  forward-port port="8123" protocol="tcp" to-port="8123"
'
```

**Problem:** This is in FORWARD chain, Docker's NAT happens first!

### The Only Real Solution: Helper Script

You could create a script that reads service XMLs and generates direct.xml rules:

```python
#!/usr/bin/env python3
# generate-docker-rules.py

import xml.etree.ElementTree as ET
import glob

def generate_direct_rules(service_dir, source_network):
    """Generate direct.xml rules from service definitions"""
    rules = []
    
    for service_file in glob.glob(f"{service_dir}/*.xml"):
        tree = ET.parse(service_file)
        root = tree.getroot()
        
        # Extract port from service definition
        for port_elem in root.findall("port"):
            port = port_elem.get("port")
            protocol = port_elem.get("protocol", "tcp")
            
            # Generate direct.xml rule
            rule = f'''  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
    -s {source_network} -p {protocol} --dport {port} -j DOCKER
  </rule>'''
            rules.append(rule)
    
    return "\n".join(rules)

# Usage:
rules = generate_direct_rules("/etc/firewalld/services", "192.168.1.0/24")
print(rules)
```

**This would let you:**

```bash
# 1. Define services in firewalld/services/
firewall-cmd --permanent --new-service=myapp
firewall-cmd --permanent --service=myapp --add-port=9999/tcp

# 2. Generate direct.xml rules automatically
./generate-docker-rules.py > direct-auto.xml

# 3. Merge into direct.xml and reload
```

---

## Why --add-service is Still Useful

### Your Question

"Why is --add-service needed since we must put manually ports in direct.xml? It seems we have the syntax but it will never be used for Docker containers."

### The Answer: Different Use Cases for Different Services

**Critical distinction:** Most services run in **Docker containers** on a Home Assistant system, but some run on the **host** itself.

---

### Host Services: --add-service WORKS

**Services running on the host via systemd** (not in containers):

#### Example 1: SSH on Host

```bash
# SSH runs on host (not container)
systemctl status sshd
# Active: active (running)

# firewalld service definition WORKS:
firewall-cmd --zone=public --add-service=ssh

# Becomes (FILTER INPUT chain):
iptables -A INPUT -p tcp --dport 22 -j ACCEPT

# Service XML is used directly:
/etc/firewalld/services/ssh.xml
```

**This is the PRIMARY use case for --add-service.**

#### Example 2: Host-based Metrics Collector

```bash
# Prometheus node-exporter on host
systemctl enable node_exporter
# Listens on: 0.0.0.0:9100

# firewalld service for it:
firewall-cmd --zone=trusted --add-service=prometheus-node

# Service XML (/etc/firewalld/services/prometheus-node.xml):
<service>
  <port protocol="tcp" port="9100"/>
</service>
```

**Result:** Host service protected by zone rules, service XML used directly.

---

### Docker Services: --add-service DOESN'T WORK

**Services running in Docker containers** (most Home Assistant add-ons):

#### Example 1: Home Assistant Container

```yaml
# docker-compose.yml
services:
  homeassistant:
    image: homeassistant/home-assistant
    ports:
      - "8123:8123"  # Published to host network
```

```bash
# firewalld service does NOT work for Docker:
firewall-cmd --zone=public --add-service=homeassistant

# This adds rule to FILTER FORWARD chain
iptables -A FORWARD -p tcp --dport 8123 -j ACCEPT

# But Docker NAT happens BEFORE FORWARD chain!
# Result: Rule has NO EFFECT ❌

# Must use direct.xml instead:
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
</rule>
```

**Why:** Docker NAT happens in PREROUTING (before FORWARD where zones apply).

#### Example 2: PostgreSQL Container (Internal Only)

```yaml
# docker-compose.yml
services:
  postgres:
    ports:
      - "127.0.0.1:5432:5432"  # Localhost binding only
```

**Access patterns:**

```bash
# From host: Direct access (no firewall rule needed)
psql -h 127.0.0.1 -U postgres

# From other hosts: Use SSH tunnel
ssh -L 5432:localhost:5432 user@host
psql -h localhost -U postgres
```

**Service XML still documents security:**

```xml
<!-- services/postgresql.xml -->
<service>
  <short>PostgreSQL</short>
  <port protocol="tcp" port="5432"/>
  <metadata>
    <criticality>high</criticality>
    <never_expose>true</never_expose>
    <recommended_access>localhost-only</recommended_access>
  </metadata>
  <description>INTERNAL ONLY - Use localhost binding or SSH tunnel</description>
</service>
```

**Purpose:** Documentation + warnings, not direct firewall usage.

---

### Service XMLs: Universal Format for Both

Even though Docker containers can't use `--add-service`, the service XML format is valuable for **both** host and Docker services:

#### For Host Services

```xml
<!-- services/ssh.xml -->
<service>
  <short>SSH</short>
  <port protocol="tcp" port="22"/>
</service>
```

**Usage:**
```bash
# Direct usage by firewalld
firewall-cmd --zone=public --add-service=ssh
```

#### For Docker Services

```xml
<!-- services/homeassistant.xml -->
<service>
  <short>Home Assistant</short>
  <port protocol="tcp" port="8123"/>
  <metadata>
    <criticality>critical</criticality>
    <ingress_available>false</ingress_available>
  </metadata>
</service>
```

**Usage:**
```python
# Firewall-manager UI reads service XML
service = parse_service_xml("homeassistant.xml")
port = service.find("port").get("port")  # 8123
criticality = service.find("metadata/criticality").text

# UI generates direct.xml rule:
rule = f"-s {source_network} -p tcp --dport {port} -j DOCKER"

# UI shows metadata:
display_warning(f"Critical service: {criticality}")
```

**Benefits:**
1. **Port documentation:** "What port does this service use?"
2. **Security metadata:** Criticality, never_expose flags, alternatives
3. **Consistency:** Same XML format regardless of host vs Docker
4. **Future-proofing:** UI can automate rule generation
5. **CLI convenience:** `firewall-cmd --info-service=homeassistant`

---

### Real-World Service Distribution

**Typical Home Assistant system:**

| Service | Type | firewalld Service Usage | direct.xml Needed |
|---------|------|------------------------|------------------|
| **SSH** | Host (systemd) | ✅ Direct (`--add-service=ssh`) | ❌ No |
| **Home Assistant** | Docker | ❌ No effect | ✅ Yes |
| **Zigbee2MQTT** | Docker | ❌ No effect | ✅ Yes |
| **MQTT** | Docker | ❌ No effect | ✅ Yes |
| **PostgreSQL** | Docker (127.0.0.1) | ❌ No effect | ❌ No (localhost only) |
| **Node-RED** | Docker | ❌ No effect | ✅ Yes |
| **Grafana** | Docker | ❌ No effect | ✅ Yes |

**Summary:**
- **Few host services** (SSH, maybe monitoring agents)
- **Many Docker services** (all Home Assistant add-ons)
- **Service XMLs useful for both** (direct usage vs metadata for rule generation)

---

### Why Maintain Service XMLs at All?

**Given that Docker containers can't use them directly:**

#### 1. Documentation & Discoverability
5. **CLI convenience:** `firewall-cmd --info-service=homeassistant`

### Real-World Example

```bash
# Your infrastructure:
- Home Assistant: Docker container, port 8123 (needs direct.xml)
- SSH: Host service, port 22 (uses --add-service)
- PostgreSQL: Container, bound to 127.0.0.1:5432 (no firewall rule needed)
- Grafana: Docker container, port 3000 (needs direct.xml)

# firewalld configuration:

# 1. Zone for host SSH
firewall-cmd --zone=public --add-service=ssh

# 2. direct.xml for Docker containers
<rule>-s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER</rule>  # HA
<rule>-s 192.168.1.0/24 -p tcp --dport 3000 -j DOCKER</rule>  # Grafana

# 3. Service definitions exist for ALL of them (documentation)
/etc/firewalld/services/
  ├── ssh.xml              # Used by zone
  ├── homeassistant.xml    # NOT used by zone, but documents port
  ├── postgresql.xml       # NOT used at all, but warns about security
  └── grafana.xml          # NOT used by zone, but documents port
```

---

## Summary

### Why You Got DENY

**Two layers blocked you:**

1. **DOCKER-BLOCK chain:** Source IP not in LOCAL_NETWORK/24 → DROP (priority 999)
2. **Zone filtering:** Even if (1) didn't exist, zones would block (public zone only allows SSH)

### Can We Use Services in a Chain?

**No for Docker containers:**
- NAT table doesn't support firewalld service definitions
- iptables has no `-m service` match in NAT
- Need manual port rules in direct.xml

**Yes for host services:**
- Services work great in FILTER INPUT chain
- Use `--add-service=ssh` for host-level services

### Why Keep Service Definitions?

**Even though Docker ignores them:**

1. **Documentation:** Port numbers, security notes, metadata
2. **Host services:** SSH, systemd services use them
3. **Consistency:** Same format for all services
4. **Future automation:** Scripts can read service XMLs and generate direct.xml
5. **CLI convenience:** `firewall-cmd --info-service=myservice`

### The Trade-off

**Current approach:**
- ✅ Maximum security (per-service source filtering)
- ✅ Works with Docker NAT
- ❌ Manual port rules required

**Zones-only approach:**
- ✅ Simple service management (`--add-service`)
- ❌ Docker bypasses zone rules
- ❌ Can't filter per-service (all or nothing)

**The DOCKER-BLOCK solution is the best compromise** for Docker + firewalld coexistence.

---

**Documentation date:** 2025-10-16
