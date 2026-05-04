# Understanding DOCKER-BLOCK: The Magic Behind firewalld + Docker Integration

## The Problem This Solves

### Why Docker and firewalld Don't Play Well Together

**Docker's Behavior:**
- Docker automatically adds iptables rules when you publish ports (`-p 8123:8123`)
- These rules are added to the `DOCKER` chain in the `nat` table
- Docker rules have **priority** and run **before** firewalld rules
- Result: firewalld zone rules (like `trusted.xml`) are **bypassed completely**

**Example of the Problem:**
```bash
# You configure firewalld to only allow local network
firewall-cmd --zone=trusted --add-source=192.168.1.0/24

# You run Docker container with published port
docker run -p 8123:8123 home assistant

# What happens:
# ✅ Local network (192.168.1.x) can access → Expected
# ❌ INTERNET can also access → NOT EXPECTED!
# 
# Why? Docker's iptables rules run BEFORE firewalld checks the trusted zone
```

### Traditional "Solutions" (That Don't Work Well)

**Option 1: Disable Docker's iptables manipulation**
```json
// /etc/docker/daemon.json
{
  "iptables": false
}
```
- ❌ Breaks Docker networking completely
- ❌ Containers can't reach Internet
- ❌ Container-to-container communication breaks
- ❌ NAT doesn't work

**Option 2: Use `DOCKER-USER` chain**
```bash
# Add rules to DOCKER-USER (runs before DOCKER)
iptables -I DOCKER-USER -p tcp --dport 8123 ! -s 192.168.1.0/24 -j DROP
```
- ⚠️ Works but...
- ❌ firewalld manages iptables, creates conflicts
- ❌ Rules reset on firewalld reload
- ❌ Can't use firewalld's nice zone system
- ❌ Restart order matters (Docker vs firewalld)

**Option 3: Only bind to localhost**
```bash
docker run -p 127.0.0.1:8123:8123 homeassistant
```
- ✅ Works for localhost access
- ❌ Requires reverse proxy for all services
- ❌ Can't use firewalld source filtering
- ❌ More complex setup

---

## The DOCKER-BLOCK Solution

### What is DOCKER-BLOCK?

**DOCKER-BLOCK** is a **custom iptables chain** we create in the `nat` table's `PREROUTING` chain. It intercepts traffic **before** Docker's automatic rules process it.

### The Flow

```
Internet/LAN Packet arrives at published port (e.g., :8123)
         ↓
    [PREROUTING chain]
         ↓
    Check: Is this for a local address?
    (-m addrtype --dst-type LOCAL)
         ↓
    YES → Jump to DOCKER-BLOCK (priority 0)
         ↓
    [DOCKER-BLOCK chain - OUR RULES]
         ↓
    Check: Is source IP in LOCAL_NETWORK/24?
         ├─ YES → -j DOCKER (pass to Docker's chain)
         │         ↓
         │    [DOCKER chain - Docker's automatic rules]
         │         ↓
         │    DNAT to container IP (172.30.x.x:8123)
         │         ↓
         │    Container receives packet
         │
         └─ NO → Hit DROP rule at end of DOCKER-BLOCK
                  ↓
                Packet dropped, connection refused
```

### Why This Works

1. **Priority 0**: Our PREROUTING rule runs **before** anything else
2. **Intercepts ALL traffic**: To any published Docker port
3. **Source IP filtering**: We check `-s LOCAL_NETWORK/24` 
4. **Pass to Docker**: If allowed, `-j DOCKER` hands packet to Docker's chain
5. **Docker is happy**: Docker still manages its own rules, we just filter before them
6. **Order-independent**: Works regardless of Docker/firewalld restart order

---

## Detailed Breakdown of direct.xml

### Part 1: Chain Definitions

```xml
<!-- Docker chains (standard Docker expectations) -->
<chain ipv="ipv4" table="filter" chain="DOCKER"/>
<chain ipv="ipv4" table="nat" chain="DOCKER"/>
```

**What this does:**
- Declares that the `DOCKER` chain exists
- firewalld won't complain if it sees these chains
- Docker creates them automatically, we just acknowledge them

```xml
<!-- Custom chain for Docker port control -->
<chain ipv="ipv4" table="nat" chain="DOCKER-BLOCK"/>
```

**What this does:**
- **Creates OUR custom chain** called `DOCKER-BLOCK`
- This is the "magic" chain we control
- Lives in the `nat` table (where DNAT happens)

### Part 2: The Interception Rule

```xml
<!-- Intercept PREROUTING before Docker's rules -->
<rule ipv="ipv4" table="nat" chain="PREROUTING" priority="0">
  -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
</rule>
```

**Breaking it down:**

| Part | Explanation |
|------|-------------|
| `ipv="ipv4"` | IPv4 traffic only |
| `table="nat"` | NAT table (where port forwarding happens) |
| `chain="PREROUTING"` | Before routing decision is made |
| `priority="0"` | **CRITICAL**: Run first (lowest number = highest priority) |
| `-m addrtype --dst-type LOCAL` | Match packets destined for this machine's IPs |
| `-j DOCKER-BLOCK` | Jump to our custom chain |

**Why priority="0" is critical:**
- Docker's default rules have higher priority numbers
- Priority 0 = We run FIRST
- Without this, Docker's rules would run first and our filtering wouldn't work

### Part 3: Service Allow Rules

```xml
<!-- Home Assistant UI (8123) - ENABLED BY DEFAULT -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

**Breaking it down:**

| Part | Explanation |
|------|-------------|
| `chain="DOCKER-BLOCK"` | This rule goes in OUR chain |
| `-s LOCAL_NETWORK/24` | **Source IP filter**: Only from this subnet |
| `-p tcp` | TCP protocol |
| `-m tcp --dport 8123` | Destination port 8123 |
| `-j DOCKER` | **Pass to Docker's chain** (allow) |

**What this means:**
1. Packet arrives for port 8123
2. PREROUTING → DOCKER-BLOCK
3. Check: Is source from LOCAL_NETWORK/24?
4. YES → Jump to DOCKER chain
5. Docker's automatic rules DNAT to container
6. Packet reaches Home Assistant container

**If source is NOT from LOCAL_NETWORK:**
1. Packet arrives for port 8123
2. PREROUTING → DOCKER-BLOCK
3. Check: Is source from LOCAL_NETWORK/24?
4. NO → Rule doesn't match, continue to next rule
5. Eventually hits DROP rule at end
6. Packet dropped

### Part 4: The Default DROP Rule

```xml
<!-- Default: Drop unlisted ports -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="999">
  -j DROP
</rule>
```

**What this does:**
- **Default-deny posture**
- If a packet made it through DOCKER-BLOCK without matching any rule:
  - It's either a port we didn't explicitly allow
  - Or it's from a source IP we didn't allow
- DROP the packet unconditionally

**Why priority="999":**
- Runs LAST (highest number)
- All allow rules (priority="0") run first
- This catches everything else

---

## Why 4 Rules for Home Assistant?

Looking at the example `direct-with-home-assistant.xml`, you might see:

```xml
<!-- Set rate limit counter -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT
</rule>

<!-- Log rate limit violations -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="101">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j LOG --log-prefix "HA_RATE_LIMIT: "
</rule>

<!-- Drop rate limit violations -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j DROP
</rule>

<!-- Allow normal traffic -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="103">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

**This implements RATE LIMITING:**

1. **Rule 1 (priority 100)**: Set counter for this IP
   - Tracks how many NEW connections from each IP
   - Uses `recent` module to remember IPs

2. **Rule 2 (priority 101)**: Log if rate limit exceeded
   - If same IP made >20 NEW connections in 60 seconds
   - Log to syslog with prefix "HA_RATE_LIMIT:"

3. **Rule 3 (priority 102)**: Drop if rate limit exceeded
   - Same condition as rule 2
   - But DROP the packet instead of LOG

4. **Rule 4 (priority 103)**: Allow normal traffic
   - If rate limit NOT exceeded
   - Pass to DOCKER chain normally

**Priority order ensures:**
- 100: Count first
- 101-102: Check limit and log/drop if exceeded
- 103: If we got here, rate limit OK, allow

---

## Do You Need to List All Services?

### Short Answer: YES (in direct.xml)

**Why:**
- Each published Docker port needs an explicit allow rule
- Without a rule, traffic hits the DROP rule at the end
- This is **by design** for security (default-deny)

### Example Workflow

**You want to add MQTT (port 1883):**

```xml
<!-- MQTT Broker (1883) - Message Queue -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 1883 -j DOCKER
</rule>
```

Then reload:
```bash
firewall-cmd --reload
```

**The firewall-manager UI automates this:**
- Browse service library (30+ services)
- Select MQTT
- UI writes the rule to `direct.xml`
- UI reloads firewalld
- Done!

---

## What About firewalld Zones?

### Good Question - Why Not Use Zones?

**firewalld zones DO work** for non-Docker services:

```xml
<!-- zones/trusted.xml -->
<zone target="ACCEPT">
  <source address="192.168.1.0/24"/>
  <service name="ssh"/>
  <service name="http"/>
</zone>
```

This works great for:
- ✅ SSH (systemd service on host)
- ✅ Apache/Nginx (systemd service on host)
- ✅ Any host-level service

**BUT zones DON'T work for Docker published ports** because:

```
Packet flow for Docker port:
1. Packet arrives at eth0:8123
2. NAT PREROUTING → DOCKER chain (Docker's rule)
3. DNAT to 172.30.x.x:8123 (container IP)
4. Routing decision (now destined for 172.30.x.x)
5. FORWARD chain (Zone rules check here)
6. BUT: Zone checks source against 172.30.x.x network, not original source!
7. Result: Zone rules don't see the original source IP
```

**Docker NAT happens BEFORE zone filtering**, so zones see:
- Source: 192.168.1.50 (correct)
- Destination: 172.30.2.5 (container IP, not original :8123)
- Zone rules don't match because they're looking for traffic to eth0, not docker0

### So Why Have Zones at All?

**Zones are still useful for:**

1. **Docker bridge networks themselves**
```xml
<!-- zones/docker.xml -->
<zone target="ACCEPT">
  <interface name="docker0"/>
  <interface name="hassio"/>
</zone>
```
- Allows container-to-container communication
- Allows container-to-Internet

2. **Host services (non-Docker)**
```xml
<!-- zones/public.xml -->
<zone target="DROP">
  <interface name="eth0"/>
  <service name="ssh"/>
</zone>
```
- SSH on the host (port 22)
- firewalld UI itself (port 5000 on host)

3. **Trusted sources (VPN subnet)**
```xml
<!-- zones/trusted.xml -->
<zone target="ACCEPT">
  <source address="10.8.0.0/24"/>
</zone>
```
- WireGuard VPN subnet
- Full access to everything (host + Docker)

---

## Summary: The Big Picture

### What DOCKER-BLOCK Does

1. **Intercepts** all traffic to published Docker ports (priority 0 in PREROUTING)
2. **Filters** by source IP (`-s LOCAL_NETWORK/24`)
3. **Allows** if match → passes to Docker's chain (`-j DOCKER`)
4. **Blocks** if no match → dropped at end of chain (`-j DROP`)

### What You Need to Do

1. **Replace LOCAL_NETWORK/24** with your actual network (e.g., `192.168.1.0/24`)
2. **Add rules** for each service you want accessible (uncomment or add new)
3. **Reload firewalld** after changes (`firewall-cmd --reload`)

### What You DON'T Need to Do

- ❌ Disable Docker's iptables (`"iptables": false` NOT needed)
- ❌ Manually manage Docker's rules (Docker still manages DOCKER chain)
- ❌ Worry about restart order (works either way)
- ❌ Use DOCKER-USER chain (we use DOCKER-BLOCK instead)

---

## Advanced: IPv6 Support

```xml
<!-- IPv6 chains -->
<chain ipv="ipv6" table="filter" chain="DOCKER"/>
<chain ipv="ipv6" table="nat" chain="DOCKER"/>
<chain ipv="ipv6" table="nat" chain="DOCKER-BLOCK"/>

<!-- IPv6 interception -->
<rule ipv="ipv6" table="nat" chain="PREROUTING" priority="0">
  -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
</rule>

<!-- IPv6 service rules (example) -->
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s fd00::/8 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>

<!-- IPv6 default drop -->
<rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="999">
  -j DROP
</rule>
```

Same concept, just for IPv6.

---

## Troubleshooting

### "Can't access my service from local network"

**Check:**
1. Is LOCAL_NETWORK/24 replaced with your actual network?
2. Is the rule uncommented in `direct.xml`?
3. Did you reload firewalld? (`firewall-cmd --reload`)
4. Is the port correct in the rule?

```bash
# Check current rules
iptables -t nat -L DOCKER-BLOCK -n -v

# Should see your rule with packet counts
```

### "Service accessible from Internet (BAD!)"

**Check:**
1. Do you have the DROP rule at priority 999?
2. Is `-s LOCAL_NETWORK/24` in your allow rules?
3. Did you accidentally set `LOCAL_NETWORK/24` to `0.0.0.0/0`?

```bash
# Test from outside network (should be blocked)
curl http://YOUR_PUBLIC_IP:8123
# Should timeout or refuse connection
```

### "Docker containers can't reach Internet"

**Check:**
1. Is docker zone set to ACCEPT?
2. Are docker interfaces in the docker zone?

```bash
# Check docker zone
firewall-cmd --zone=docker --list-all

# Should show docker0, hassio interfaces
```

---

## References

- [firewalld documentation](https://firewalld.org/documentation/)
- [Docker iptables documentation](https://docs.docker.com/network/iptables/)
- [iptables NAT table](https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.html)

---

**Last Updated:** 2025-10-16
