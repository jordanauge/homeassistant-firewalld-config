# Alternative Approaches: Could This Be More Modular?

## TL;DR

**Current approach (direct rules) is the cleanest solution** for Docker + firewalld integration. Alternatives exist but have significant trade-offs. This document explores other options and explains why we chose direct rules.

---

## Current Approach: Direct Rules in NAT Table

**What we do:**
```xml
<!-- One rule per service -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m tcp --dport 8123 -j DOCKER
</rule>
```

**Pros:**
- ✅ Simple and explicit
- ✅ Full control over priority
- ✅ Works at NAT level (before Docker's rules)
- ✅ Easy to audit (all rules in one file)
- ✅ No dependencies on other firewalld features

**Cons:**
- ❌ Must repeat port number for each service
- ❌ Verbose for many services (but manageable with UI)
- ❌ Can't reference firewalld service definitions

---

## Alternative 1: Reference firewalld Service Definitions

### The Idea

**Could we reference service XMLs instead of hardcoding ports?**

```xml
<!-- Hypothetical syntax (doesn't work) -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -m service --service homeassistant -j DOCKER
</rule>
```

This would read the port from `services/homeassistant.xml`:
```xml
<service>
  <short>Home Assistant</short>
  <port protocol="tcp" port="8123"/>
</service>
```

### Why This Doesn't Work

**iptables has no concept of firewalld services.**

- firewalld services are **abstractions** that firewalld expands into iptables rules
- Direct rules are **raw iptables** - firewalld passes them through unchanged
- iptables has no `-m service` module

**Where services DO work:**
- In firewalld **zones** (`<service name="homeassistant"/>` in `trusted.xml`)
- In firewalld **rich rules** (see Alternative 2)

**Verdict:** ❌ **Not possible** with direct rules

---

## Alternative 2: Rich Rules Instead of Direct Rules

### The Idea

**Use firewalld's rich rule syntax instead of raw iptables.**

```xml
<!-- zones/trusted.xml -->
<zone>
  <source address="192.168.1.0/24"/>
  
  <!-- Rich rule for Docker port -->
  <rule family="ipv4" priority="0">
    <service name="homeassistant"/>
    <forward-port port="8123" protocol="tcp" to-port="8123" to-addr="172.30.2.5"/>
  </rule>
</zone>
```

**Or using rich rule in direct.xml:**
```xml
<!-- This doesn't work either -->
<rule>
  rule family="ipv4" source address="192.168.1.0/24" service name="homeassistant" accept
</rule>
```

### Why This Doesn't Work for Docker

**Rich rules run in the FILTER table, after Docker's NAT.**

```
Packet flow with rich rules:
1. Packet arrives → eth0:8123
2. NAT PREROUTING → Docker's DNAT to 172.30.x.x
3. Routing decision
4. FILTER FORWARD → Rich rules check HERE
   └─ But destination is now 172.30.x.x (container IP)
   └─ Rich rule doesn't match original port 8123
```

**Rich rules can reference services**, but they:
- ❌ Run too late in the packet flow (after Docker's NAT)
- ❌ Can't intercept before Docker
- ❌ Would need to match container IPs (dynamic, unreliable)

**Verdict:** ❌ **Not suitable** for Docker (same reason zones fail)

---

## Alternative 3: DOCKER-USER Chain (Standard Docker Approach)

### The Idea

**Use Docker's recommended `DOCKER-USER` chain instead of custom `DOCKER-BLOCK`.**

```bash
# Add rules to DOCKER-USER
iptables -I DOCKER-USER -p tcp --dport 8123 ! -s 192.168.1.0/24 -j DROP
```

**Docker documentation recommends this** for custom filtering.

### Why This Conflicts with firewalld

**firewalld manages iptables, creating conflicts.**

| Issue | Description |
|-------|-------------|
| **Rule persistence** | Rules added with `iptables` command are lost on firewalld reload |
| **Restart order matters** | If Docker starts first, rules lost when firewalld starts |
| **Conflicts** | firewalld and manual iptables fight for control |
| **No direct.xml support** | firewalld's `direct.xml` targets PREROUTING, not DOCKER-USER |

**Could we add DOCKER-USER rules in direct.xml?**

```xml
<!-- This WOULD work technically -->
<rule ipv="ipv4" table="filter" chain="DOCKER-USER" priority="0">
  -p tcp --dport 8123 ! -s 192.168.1.0/24 -j DROP
</rule>
```

**But why not?**
- ✅ Would work (DOCKER-USER runs before DOCKER chain)
- ❌ Less elegant (negative logic with `! -s`)
- ❌ Filter table instead of NAT (less intuitive for port forwarding)
- ❌ Docker-specific chain (less portable)

**Verdict:** ⚠️ **Possible alternative**, but less clean than DOCKER-BLOCK

---

## Alternative 4: Disable Docker iptables Management

### The Idea

**Tell Docker to stop managing iptables entirely.**

```json
// /etc/docker/daemon.json
{
  "iptables": false
}
```

Then use firewalld zones and rich rules normally.

### Why This Breaks Everything

**Docker networking relies on iptables for NAT and filtering.**

- ❌ Container-to-Internet: Broken (no MASQUERADE)
- ❌ Port publishing: Broken (no DNAT)
- ❌ Container-to-container: Broken (no FORWARD rules)
- ❌ Must manually configure ALL networking

**Verdict:** ❌ **Not practical** (breaks Docker completely)

---

## Alternative 5: Bind Containers to Localhost + Reverse Proxy

### The Idea

**Don't publish ports to network, bind to localhost only.**

```yaml
# docker-compose.yml
services:
  homeassistant:
    ports:
      - "127.0.0.1:8123:8123"  # Localhost only
```

Then use a reverse proxy (nginx, Traefik) with firewalld zone rules.

### Why This Works But Is Complex

**Pros:**
- ✅ firewalld zones work normally (reverse proxy is a host service)
- ✅ Can use service definitions
- ✅ Centralized SSL/TLS termination

**Cons:**
- ❌ Requires reverse proxy for every service
- ❌ More complex setup (proxy config + firewall)
- ❌ Extra hop (performance impact)
- ❌ Can't filter by source IP per service without complex proxy config

**Verdict:** ⚠️ **Valid approach** for large deployments, overkill for simple setups

---

## Alternative 6: Kubernetes NetworkPolicies

### The Idea

**Use Kubernetes instead of Docker Compose.**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: homeassistant-ingress
spec:
  podSelector:
    matchLabels:
      app: homeassistant
  ingress:
  - from:
    - ipBlock:
        cidr: 192.168.1.0/24
    ports:
    - protocol: TCP
      port: 8123
```

### Why This Is Overkill

**Pros:**
- ✅ Native network policies
- ✅ Declarative config
- ✅ Service-level abstraction

**Cons:**
- ❌ Requires entire Kubernetes stack
- ❌ Massive complexity for simple setups
- ❌ Home Assistant OS doesn't use Kubernetes

**Verdict:** ❌ **Wrong tool** for Home Assistant deployments

---

## Alternative 7: Generate Direct Rules from Service Definitions

### The Idea

**Write a script that reads service XMLs and generates direct rules.**

```python
# generate_rules.py
services = parse_services_dir("/etc/firewalld/services")
for service in services:
    for port in service.ports:
        print(f'<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">')
        print(f'  -s LOCAL_NETWORK/24 -p {port.protocol} --dport {port.number} -j DOCKER')
        print(f'</rule>')
```

**Run before firewalld reload:**
```bash
python generate_rules.py > /etc/firewalld/direct.xml
firewall-cmd --reload
```

### Why This Is What firewall-manager UI Does

**This is EXACTLY what the firewall-manager project does!**

**Pros:**
- ✅ Service definitions in XML (with metadata)
- ✅ Direct rules generated automatically
- ✅ Best of both worlds (readable services + working rules)
- ✅ 30+ services pre-defined

**Cons:**
- ❌ Requires separate tool (but we built it!)
- ❌ Manual sync if editing direct.xml directly

**Verdict:** ✅ **This is our solution** (firewall-manager UI)

---

## Are Service XMLs Still Needed?

### In homeassistant-firewalld-config/

**No, service XMLs in `firewalld/services/` are NOT strictly needed.**

**What's in the repo:**
```
firewalld/
├── direct.xml           ← Actually used (has the rules)
└── services/
    └── homeassistant.xml ← NOT used by direct.xml
```

**The service XML is there for:**
1. **Documentation** - Shows what Home Assistant service is
2. **Zone compatibility** - If someone adds it to a zone
3. **Completeness** - Standard firewalld structure

**Could we remove it?** Yes, without affecting functionality.

### In firewall-manager/

**Yes, service XMLs in `firewall-manager/services/` ARE essential.**

**What's in firewall-manager:**
```
services/
├── homeassistant.xml  ← Contains metadata
├── mqtt.xml
├── zigbee2mqtt.xml
└── ... (30 total)
```

**These are NOT firewalld services**, they're **service definitions with embedded metadata**:
```xml
<service>
  <port protocol="tcp" port="8123"/>
  <!--
  metadata:
    display_name: "Home Assistant"
    category: "critical"
    criticality: "critical"
    security_notes: "Essential for all HA functionality"
    recommended_access: "home"
  -->
</service>
```

**The UI reads these to:**
1. Generate direct.xml rules
2. Show security recommendations
3. Categorize services
4. Provide context in UI

**Could we remove them?** No, they're the core data source for the UI.

---

## Summary: Why Direct Rules Are Best

| Approach | Complexity | Effectiveness | Verdict |
|----------|-----------|---------------|---------|
| **Direct rules (current)** | Low | ✅ Works perfectly | ✅ **Best choice** |
| Reference service definitions | N/A | ❌ Not possible | ❌ Can't do |
| Rich rules | Low | ❌ Wrong packet stage | ❌ Doesn't work |
| DOCKER-USER chain | Low | ⚠️ Works but messy | ⚠️ Alternative |
| Disable Docker iptables | High | ❌ Breaks networking | ❌ Not practical |
| Reverse proxy + zones | High | ✅ Works | ⚠️ Overkill |
| Kubernetes | Very High | ✅ Works | ❌ Wrong tool |
| **Generate from service XMLs** | Low | ✅ Works perfectly | ✅ **Our solution** |

---

## Recommendation

**Keep the current approach:**

1. **Direct rules in `direct.xml`** for simple/manual deployments
2. **firewall-manager UI** for complex deployments with many services
3. **Service XMLs with metadata** in firewall-manager (data source)
4. **Minimal service XMLs** in homeassistant-firewalld-config (documentation only)

The verbosity of listing each service is a **feature, not a bug** - it makes the security policy explicit and auditable.

---

## Could We Make It More Modular?

**Yes, here are some ideas for future enhancement:**

### 1. Service Groups

```xml
<!-- services/groups/media.xml -->
<service-group name="media-stack">
  <service name="plex" port="32400"/>
  <service name="sonarr" port="8989"/>
  <service name="radarr" port="7878"/>
</service-group>
```

Then in direct.xml:
```xml
<!-- This doesn't exist in firewalld, but we could implement in firewall-manager UI -->
<service-group name="media-stack" source="192.168.1.0/24"/>
```

**Implementation:** firewall-manager UI could support "enable all media services" button.

### 2. Templates with Variables

```xml
<!-- services/homeassistant.xml -->
<service>
  <port protocol="tcp" port="8123"/>
  <template>
    <rule chain="DOCKER-BLOCK" priority="0">
      -s ${TRUSTED_NETWORK} -p tcp --dport ${PORT} -j DOCKER
    </rule>
  </template>
</service>
```

**Implementation:** Build-time template expansion (similar to Jinja2).

### 3. Port Ranges

```xml
<!-- For torrents with dynamic port ranges -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
  -s LOCAL_NETWORK/24 -p tcp -m multiport --dports 6881:6889 -j DOCKER
</rule>
```

**Already possible** with iptables syntax, just not used in our examples.

---

**Last Updated:** 2025-10-16
