# Security Modes & Failure Scenarios

## Critical Clarification: Why direct.xml Works When firewalld Stops

### The Confusion

**Question:** "How can direct.xml be effective when firewalld is not running, since it's a firewalld configuration file?"

**Answer:** It's about **when** the rules are loaded vs **when** they persist.

---

## How firewalld and iptables Interact

### Normal Operation (firewalld Running)

```
1. System boots
2. firewalld starts
3. firewalld reads /etc/firewalld/direct.xml
4. firewalld translates XML → iptables commands
5. iptables rules loaded into Linux kernel
6. Kernel enforces rules (NOT firewalld daemon)
```

**Key insight:** Once loaded, **iptables rules live in the Linux kernel**, not in the firewalld daemon.

### What Happens When firewalld Stops

```bash
# firewalld running
systemctl status firewalld
# ● firewalld.service - active

# Check iptables (rules are there)
iptables -t nat -L DOCKER-BLOCK
# Chain DOCKER-BLOCK (1 references)
# -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
# -j DROP

# Stop firewalld
systemctl stop firewalld

# Check iptables AGAIN
iptables -t nat -L DOCKER-BLOCK
# Chain DOCKER-BLOCK (1 references)
# -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
# -j DROP
# ↑ RULES STILL THERE! ↑
```

**Why:** The Linux kernel's netfilter subsystem keeps the rules **until explicitly flushed**.

### The Lifecycle

```
┌─────────────────────────────────────────────────────┐
│ Phase 1: Loading (firewalld running)               │
├─────────────────────────────────────────────────────┤
│ firewalld reads direct.xml                          │
│         ↓                                           │
│ Generates iptables commands                         │
│         ↓                                           │
│ Loads into kernel netfilter                         │
└─────────────────────────────────────────────────────┘
                        ↓
┌─────────────────────────────────────────────────────┐
│ Phase 2: Enforcement (kernel, independent)         │
├─────────────────────────────────────────────────────┤
│ Linux kernel netfilter processes packets            │
│ Uses loaded iptables rules                          │
│ firewalld daemon NOT involved in packet processing  │
│                                                      │
│ firewalld stops? Rules PERSIST in kernel           │
│ Only flushed when:                                  │
│   - Explicit flush: iptables -F                     │
│   - System reboot                                   │
│   - firewalld restart (reload rules)                │
└─────────────────────────────────────────────────────┘
```

### Comparison with Zone Rules

**Zone rules (zones/trusted.xml, zones/public.xml):**

```bash
# firewalld running
iptables -L FORWARD
# Chain FORWARD
# -i eth0 -j REJECT  (public zone: DROP)

# firewalld stops
systemctl stop firewalld

# Check FORWARD chain
iptables -L FORWARD
# Chain FORWARD (policy ACCEPT)
# ← EMPTY! Zone rules REMOVED by firewalld on stop
```

**Why different?**

| Aspect | direct.xml | zones/*.xml |
|--------|-----------|-------------|
| **Loaded by** | firewalld → kernel | firewalld → kernel |
| **When stops** | Rules PERSIST | Rules REMOVED |
| **Why** | Direct rules = "permanent" | Zones = "managed by firewalld" |
| **Analogy** | Manual iptables rules | Firewall policy |

**firewalld's behavior:**
- `direct.xml` rules: "User knows what they're doing, leave them alone"
- Zone rules: "I manage these, clean up on exit"

---

## Security Modes

### Mode 1: Minimal Setup (Basic Security)

**Goal:** Protect Docker ports with minimal complexity

**Configuration:**

```xml
<!-- direct.xml - Minimal -->
<direct>
  <chain ipv="ipv4" table="nat" chain="DOCKER-BLOCK"/>
  
  <rule ipv="ipv4" table="nat" chain="PREROUTING" priority="0">
    -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
  </rule>
  
  <!-- Home Assistant only -->
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
    -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
  </rule>
  
  <!-- NO DROP RULE -->
  <!-- Relies on zones for blocking -->
</direct>
```

```xml
<!-- zones/public.xml -->
<zone target="DROP">
  <interface name="eth0"/>
  <service name="ssh"/>
</zone>
```

**Protection:**
- ✅ Normal operation: Zones block unauthorized access
- ❌ **firewalld stops: ALL Docker ports exposed**
- ❌ Zone misconfiguration: Ports exposed

**Use case:** Testing, non-critical systems, learning

---

### Mode 2: Standard Setup (Recommended)

**Goal:** Secure with defense-in-depth, reasonable overhead

**Configuration:**

```xml
<!-- direct.xml - Standard -->
<direct>
  <chain ipv="ipv4" table="nat" chain="DOCKER-BLOCK"/>
  
  <rule ipv="ipv4" table="nat" chain="PREROUTING" priority="0">
    -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
  </rule>
  
  <!-- Explicitly allowed services -->
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
    -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
  </rule>
  
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
    -s 192.168.1.0/24 -p tcp --dport 1883 -j DOCKER
  </rule>
  
  <!-- DEFAULT-DENY: Essential for fail-safe -->
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="999">
    -j DROP
  </rule>
</direct>
```

```xml
<!-- zones/public.xml -->
<zone target="DROP">
  <interface name="eth0"/>
  <service name="ssh"/>
</zone>

<!-- zones/trusted.xml -->
<zone target="ACCEPT">
  <source address="192.168.1.0/24"/>
</zone>
```

**Protection:**
- ✅ Normal operation: Both layers protect
- ✅ firewalld stops: DROP rule persists, only listed services accessible
- ✅ Zone misconfiguration: DROP rule catches mistakes

**Overhead:**
- Low CPU impact (2-3 rule checks)
- Must list each service explicitly
- Clear audit trail

**Use case:** Production Home Assistant, most users

---

### Mode 3: Ultra-Reliable (Paranoid)

**Goal:** Maximum fail-safe, acceptable loss of non-critical services during failure

**Configuration:**

```xml
<!-- direct.xml - Ultra-Reliable -->
<direct>
  <chain ipv="ipv4" table="nat" chain="DOCKER-BLOCK"/>
  <chain ipv="ipv4" table="nat" chain="DOCKER-CRITICAL"/>
  
  <!-- Intercept all traffic -->
  <rule ipv="ipv4" table="nat" chain="PREROUTING" priority="0">
    -m addrtype --dst-type LOCAL -j DOCKER-BLOCK
  </rule>
  
  <!-- ========================================== -->
  <!-- CRITICAL SERVICES - Always accessible      -->
  <!-- Even if firewalld stops or misconfigured   -->
  <!-- ========================================== -->
  
  <!-- Home Assistant UI - CRITICAL -->
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="0">
    -s 192.168.1.0/24 -p tcp --dport 8123 -j DOCKER
  </rule>
  
  <!-- SSH (host) - Emergency access -->
  <!-- Already handled by zones, but redundant here -->
  
  <!-- ========================================== -->
  <!-- NON-CRITICAL SERVICES                      -->
  <!-- Acceptable to lose during firewalld failure -->
  <!-- ========================================== -->
  
  <!-- Zigbee2MQTT - Non-critical (use Ingress) -->
  <!-- NOT in direct.xml, relies on zones only -->
  
  <!-- Media services - Non-critical -->
  <!-- NOT in direct.xml, relies on zones only -->
  
  <!-- DEFAULT-DENY: Block everything else -->
  <rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="999">
    -j DROP
  </rule>
</direct>
```

**Additional: Conditional Rules for Zones**

```xml
<!-- zones/trusted.xml - Extended services when firewalld OK -->
<zone target="ACCEPT">
  <source address="192.168.1.0/24"/>
  <service name="zigbee2mqtt"/>
  <service name="mqtt"/>
  <service name="nodered"/>
  <!-- Non-critical services here -->
</zone>
```

**Behavior:**

| Scenario | Critical Services (8123) | Non-Critical (Zigbee2MQTT) |
|----------|-------------------------|---------------------------|
| **Normal** | ✅ Accessible (both layers) | ✅ Accessible (zones) |
| **firewalld stops** | ✅ Accessible (DROP rule + allow) | ❌ **BLOCKED** (only critical persist) |
| **Zone misconfigured** | ✅ Accessible (DROP rule) | ❌ **BLOCKED** (not in direct.xml) |

**Philosophy:**
- **Fail-safe, not fail-over:** System degrades gracefully
- **Critical services protected at all costs**
- **Non-critical services: Acceptable loss during failure**
- **Human intervention required to restore full functionality**

**Overhead:**
- Slight redundancy (critical services in both direct.xml + zones)
- Clear separation of critical vs non-critical
- Easier to audit and understand

**Use case:** 
- Critical infrastructure (security systems, automation)
- Remote systems (hard to access physically)
- High-value targets (public-facing servers)

---

## Failure Mode Analysis

### Scenario: firewalld Service Stops

**Mode 1 (Minimal - No DROP):**
```
Result: ALL Docker ports exposed
Action required: EMERGENCY - Restart firewalld immediately
Risk: HIGH
```

**Mode 2 (Standard - With DROP):**
```
Result: Only listed services in direct.xml accessible
Action required: Restart firewalld for full functionality
Risk: LOW (fail-safe)
```

**Mode 3 (Ultra-Reliable - Critical Only):**
```
Result: Only critical services (HA UI) accessible
Effect: Non-critical services offline until firewalld restored
Action required: Investigate failure, restart firewalld
Risk: MINIMAL (acceptable degradation)
```

---

## UI Detection & Alerts

### Firewall Manager Should Monitor

#### Health Checks

```python
# app.py additions

def check_firewall_health():
    """Monitor firewall system health"""
    health = {
        "firewalld_running": False,
        "rules_loaded": False,
        "mode": None,
        "issues": []
    }
    
    # Check firewalld service
    result = subprocess.run(['systemctl', 'is-active', 'firewalld'], 
                          capture_output=True, text=True)
    health['firewalld_running'] = (result.stdout.strip() == 'active')
    
    if not health['firewalld_running']:
        health['issues'].append({
            "severity": "critical",
            "message": "firewalld service not running",
            "action": "systemctl start firewalld"
        })
    
    # Check if DROP rule exists (indicates Standard/Ultra mode)
    result = subprocess.run(['iptables', '-t', 'nat', '-L', 'DOCKER-BLOCK', '-n'],
                          capture_output=True, text=True)
    
    if '-j DROP' in result.stdout:
        health['mode'] = 'standard' if health['firewalld_running'] else 'degraded'
        if not health['firewalld_running']:
            health['issues'].append({
                "severity": "warning",
                "message": "Running in degraded mode (fail-safe active)",
                "action": "Only critical services accessible. Restart firewalld."
            })
    else:
        health['mode'] = 'minimal'
        if not health['firewalld_running']:
            health['issues'].append({
                "severity": "critical",
                "message": "NO FAIL-SAFE! All Docker ports exposed!",
                "action": "IMMEDIATE: Restart firewalld or add DROP rule"
            })
    
    # Check zone configuration
    if health['firewalld_running']:
        result = subprocess.run(['firewall-cmd', '--get-active-zones'],
                              capture_output=True, text=True)
        # Analyze zones...
    
    return health

# API endpoint
@app.route('/api/health/firewall')
def firewall_health():
    return jsonify(check_firewall_health())
```

#### Alert Levels

| Level | Condition | UI Display | Action |
|-------|-----------|------------|--------|
| 🟢 **OK** | firewalld running + DROP rule | Green badge | None |
| 🟡 **DEGRADED** | firewalld stopped + DROP rule | Yellow warning | "Restart firewalld to restore full services" |
| 🔴 **CRITICAL** | firewalld stopped + NO DROP | Red alert + sound | "IMMEDIATE: System exposed! Restart firewalld!" |
| ⚠️ **WARNING** | Zone misconfiguration detected | Orange warning | "Review zone configuration" |

#### Notification Channels

```yaml
# notifications.yaml
alerts:
  firewalld_stopped:
    enabled: true
    channels:
      - home_assistant_notification
      - email
      - syslog
    message: "Firewall degraded: firewalld service stopped"
  
  no_failsafe:
    enabled: true
    channels:
      - home_assistant_notification
      - email
      - syslog
      - telegram  # If configured
    message: "CRITICAL: Firewall exposed without fail-safe"
    priority: critical
```

---

## Configuration Recommendations

### Decision Tree

```
Start: What's your priority?

├─ SIMPLICITY (learning, testing)
│  └─> Mode 1: Minimal Setup
│     - No DROP rule
│     - Rely on zones only
│     - Accept risk of firewalld failure
│
├─ SECURITY (most users, production)
│  └─> Mode 2: Standard Setup
│     - DROP rule included
│     - Defense-in-depth
│     - Minimal overhead
│     - Fail-safe by default
│
└─ RELIABILITY (critical infrastructure)
   └─> Mode 3: Ultra-Reliable
      - Critical services in direct.xml (persist)
      - Non-critical in zones only (acceptable loss)
      - Graceful degradation
      - Human intervention for full restore
```

### When to Use Each Mode

**Mode 1 (Minimal):**
- ✅ Learning firewalld/Docker interaction
- ✅ Development systems
- ✅ You have robust monitoring and auto-restart
- ❌ Production systems
- ❌ Remote/hard-to-access systems

**Mode 2 (Standard):**
- ✅ Most Home Assistant installations
- ✅ Production systems
- ✅ Good balance security/complexity
- ✅ Recommended default

**Mode 3 (Ultra-Reliable):**
- ✅ Security systems (cameras, alarms)
- ✅ Critical automation (HVAC, safety)
- ✅ Remote locations (vacation home)
- ✅ High-value targets
- ⚠️ Acceptable to lose non-critical services temporarily

---

## Summary: The Persistence Paradox

### Key Takeaway

**direct.xml rules PERSIST when firewalld stops** because:

1. firewalld **loads** rules into Linux kernel netfilter
2. Kernel enforces rules **independently** of firewalld daemon
3. Rules remain until **explicitly flushed** or **system reboot**
4. Zone rules are **removed** by firewalld on stop (managed cleanup)
5. Direct rules are **left alone** (assumed to be manual/permanent)

### This Is Why Default-Deny Matters

**Without DROP rule:**
- firewalld stops → Zone rules gone → Docker ports exposed

**With DROP rule:**
- firewalld stops → DROP rule persists → Only allowed services accessible

### Configuration Mode Choice

| Priority | Mode | Trade-off |
|----------|------|-----------|
| Simplicity | Minimal | Risk of exposure during failure |
| Security | Standard | Slight overhead, explicit rules |
| Reliability | Ultra-Reliable | Acceptable service loss, graceful degradation |

**Recommendation:** Start with **Standard** (Mode 2), upgrade to **Ultra-Reliable** (Mode 3) if system is critical.

⚠️ **Critical Note:** This document covers scenarios where firewalld stops or fails to restart. For analysis of what happens if **firewalld never starts** (boot-time failure), see [FAILURE-MODES.md](FAILURE-MODES.md). For cloud/VPS deployments, iptables-persistent is strongly recommended as a fail-safe layer.

---

**Documentation date:** 2025-10-16
