# Failure Modes & Security Posture Analysis

⚠️ **Critical Security Analysis:** This document covers ALL failure scenarios, including cases not commonly discussed in firewalld documentation.

---

## Overview: What Can Go Wrong?

When implementing firewall rules, you must consider three distinct failure scenarios:

1. **firewalld stops after running** (covered in SECURITY-MODES.md)
2. **firewalld fails to restart** (covered in SECURITY-MODES.md)
3. **firewalld NEVER starts** ⚠️ **CRITICAL GAP** (covered here)

---

## Scenario 1: firewalld Stops After Running ✅ PROTECTED

### What Happens

```bash
# System boots normally
systemctl start firewalld
# firewalld loads direct.xml → iptables rules into kernel

# Later, firewalld crashes or stops
systemctl stop firewalld

# CHECK: Are we still protected?
iptables -t nat -L DOCKER-BLOCK
# Chain DOCKER-BLOCK (rules still present)
# ✅ PROTECTED: Rules persist in kernel
```

### Security Posture

| Mode | Result | Why |
|------|--------|-----|
| **Standard Mode** | ✅ **SECURE** | DROP rule persists in kernel |
| **Ultra-Reliable** | ✅ **SECURE** | Critical services persist |
| **Minimal Mode** | ❌ **EXPOSED** | No DROP rule, zones removed |

**Verdict:** Standard and Ultra-Reliable modes remain secure.

---

## Scenario 2: firewalld Fails to Restart ✅ PROTECTED

### What Happens

```bash
# firewalld was running fine
systemctl status firewalld
# ● firewalld.service - active (running)

# System update or manual restart
systemctl restart firewalld

# Restart FAILS (corrupted config, package issue, etc.)
# Failed to start firewalld.service: Unit firewalld.service not found
```

### Security Posture

**Critical Question:** Are the OLD rules still in the kernel?

**Answer:** YES! Unless explicitly flushed:

```bash
# firewalld restart failed, but check iptables:
iptables -t nat -L DOCKER-BLOCK
# Chain DOCKER-BLOCK (OLD rules still present)
# ✅ PROTECTED: Old rules remain until:
#    - iptables -F (explicit flush)
#    - System reboot
#    - Successful firewalld restart
```

| Mode | Result | Why |
|------|--------|-----|
| **Standard Mode** | ✅ **SECURE** | Old DROP rule persists |
| **Ultra-Reliable** | ✅ **SECURE** | Old critical rules persist |
| **Minimal Mode** | ⚠️ **PARTIAL** | Old DOCKER-BLOCK rules persist, but no DROP |

**Verdict:** You remain protected with the LAST KNOWN GOOD configuration until reboot.

---

## Scenario 3: firewalld NEVER Starts ❌ CRITICAL

### What Happens

```bash
# System boots
# firewalld FAILS to start (package broken, systemd issue, etc.)
systemctl status firewalld
# ● firewalld.service - failed (Result: exit-code)

# CHECK: Are we protected?
iptables -t nat -L DOCKER-BLOCK
# iptables: No chain/target/match by that name
# ❌ NO PROTECTION: Rules were never loaded
```

### Security Posture

**This is the CRITICAL FAILURE MODE:**

| Mode | Result | Impact |
|------|--------|--------|
| **Standard Mode** | ❌ **EXPOSED** | No DOCKER-BLOCK chain, all Docker ports open |
| **Ultra-Reliable** | ❌ **EXPOSED** | No DOCKER-BLOCK chain, all Docker ports open |
| **Minimal Mode** | ❌ **EXPOSED** | No DOCKER-BLOCK chain, all Docker ports open |

**All modes fail if firewalld never starts.**

### Real-World Causes

1. **Package corruption during update**
   ```bash
   apt-get update && apt-get upgrade
   # firewalld package corrupted
   # System reboots → firewalld won't start
   ```

2. **Systemd dependency issue**
   ```bash
   # network.target not reached
   # firewalld.service depends on network → never starts
   ```

3. **Configuration error**
   ```bash
   # Syntax error in /etc/firewalld/firewalld.conf
   # firewalld fails to parse config → exits immediately
   ```

4. **Permission issue**
   ```bash
   # /etc/firewalld ownership changed
   # firewalld can't read config → fails to start
   ```

---

## Solution: iptables Persistent Rules ✅ RECOMMENDED

### The Gap

**Problem:** firewalld-based solutions (direct.xml) only work IF firewalld starts successfully.

**Solution:** Add a **second layer of defense** using native iptables persistence that loads BEFORE any firewall daemon.

### Implementation

#### Option A: iptables-persistent (Debian/Ubuntu)

```bash
# Install
sudo apt-get install iptables-persistent

# Save current rules (after firewalld is working)
sudo iptables-save > /etc/iptables/rules.v4
sudo ip6tables-save > /etc/iptables/rules.v6

# Rules are loaded at boot BEFORE firewalld
# Priority: kernel → iptables-persistent → firewalld → Docker
```

**Verification:**
```bash
# Disable firewalld
sudo systemctl stop firewalld
sudo systemctl disable firewalld

# Reboot
sudo reboot

# After reboot (firewalld NEVER ran)
iptables -t nat -L DOCKER-BLOCK
# ✅ Chain DOCKER-BLOCK exists (loaded from /etc/iptables/rules.v4)
```

#### Option B: systemd service with iptables-restore

Create a custom systemd service that loads rules before firewalld:

```bash
# /etc/systemd/system/iptables-bootstrap.service
[Unit]
Description=Bootstrap iptables rules before firewalld
Before=firewalld.service docker.service
After=network-pre.target
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/iptables-restore /etc/iptables/bootstrap-rules.v4
ExecStart=/usr/sbin/ip6tables-restore /etc/iptables/bootstrap-rules.v6
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
```

**Generate bootstrap rules:**
```bash
# With firewalld running and configured correctly:
sudo iptables-save -t nat > /etc/iptables/bootstrap-rules.v4

# Edit to keep ONLY critical rules:
# - DOCKER-BLOCK chain creation
# - Essential service rules (Home Assistant, SSH)
# - DEFAULT DROP rule

# Enable service
sudo systemctl enable iptables-bootstrap.service
sudo systemctl start iptables-bootstrap.service
```

#### Option C: iptables.rules in /etc/network/if-pre-up.d (Debian)

```bash
# Create pre-up script
sudo nano /etc/network/if-pre-up.d/iptables

#!/bin/sh
/sbin/iptables-restore < /etc/iptables/rules.v4
/sbin/ip6tables-restore < /etc/iptables/rules.v6

# Make executable
sudo chmod +x /etc/network/if-pre-up.d/iptables
```

---

## Recommended Architecture: Defense in Depth

### Layer 1: Bootstrap iptables (Fail-Safe)

- **Purpose:** Protect system if firewalld fails to start
- **Scope:** ONLY critical services (Home Assistant, SSH)
- **Method:** iptables-persistent or systemd service
- **Rules:** Minimal set in DOCKER-BLOCK chain with DROP

### Layer 2: firewalld (Primary Management)

- **Purpose:** Dynamic management, full feature set
- **Scope:** All services, zones, advanced rules
- **Method:** direct.xml + zones/*.xml
- **Rules:** Complete configuration

### How They Work Together

```
System Boot
    ↓
┌─────────────────────────────────────────┐
│ Layer 1: iptables-persistent           │
│ Loads: /etc/iptables/rules.v4          │
│                                         │
│ DOCKER-BLOCK chain created              │
│ Critical rules loaded:                  │
│   - 192.168.1.0/24 → 8123 (HA)         │
│   - DROP all other                      │
│                                         │
│ ✅ MINIMUM SECURITY established         │
└─────────────────────────────────────────┘
    ↓
┌─────────────────────────────────────────┐
│ Layer 2: firewalld starts              │
│ Loads: /etc/firewalld/direct.xml       │
│                                         │
│ Case A: firewalld succeeds              │
│   → Reloads DOCKER-BLOCK with full set │
│   → Zones active                        │
│   → Full protection                     │
│                                         │
│ Case B: firewalld fails                 │
│   → Layer 1 rules remain                │
│   → Critical services protected         │
│   → Limited functionality               │
└─────────────────────────────────────────┘
```

### Trade-offs

| Approach | Pros | Cons |
|----------|------|------|
| **firewalld only** | ✅ Simple<br>✅ Dynamic management<br>✅ Zones | ❌ No protection if fails to start |
| **iptables-persistent only** | ✅ Always loads<br>✅ No daemon dependency | ❌ No dynamic management<br>❌ Manual editing |
| **Both (Defense in Depth)** | ✅ Fail-safe<br>✅ Dynamic management<br>✅ Graceful degradation | ⚠️ Complexity<br>⚠️ Two sources of truth |

---

## Failure Mode Summary Table

| Scenario | Standard Mode Only | With iptables-persistent |
|----------|-------------------|-------------------------|
| **firewalld stops after running** | ✅ SECURE (rules persist) | ✅ SECURE (rules persist) |
| **firewalld restart fails** | ✅ SECURE (old rules persist) | ✅ SECURE (old rules persist) |
| **firewalld never starts** | ❌ **EXPOSED** | ✅ **SECURE** (bootstrap rules) |
| **System reboot** | ⚠️ Depends on boot success | ✅ **SECURE** (loaded before firewalld) |
| **iptables flush accident** | ❌ **EXPOSED** (until firewalld reload) | ⚠️ Partial (bootstrap reloads on reboot) |

---

## Recommendations by Deployment Type

### 🏠 Home Network (Behind NAT)

**Risk Level:** LOW (router provides first layer)

**Recommendation:** Standard Mode (firewalld only)
- Router NAT protects against most threats
- firewalld adds defense-in-depth
- Complexity of iptables-persistent not justified

**Exception:** If Home Assistant controls security cameras, alarms → Add iptables-persistent

### ☁️ Cloud/VPS (Public IP)

**Risk Level:** HIGH (directly exposed to internet)

**Recommendation:** ALWAYS use iptables-persistent
- No router protection
- Firewall is ONLY layer between internet and services
- Must handle firewalld failure gracefully

**Implementation:** Defense in Depth (both layers)

### 🏢 Remote/Critical Infrastructure

**Risk Level:** CRITICAL (security systems, medical, industrial)

**Recommendation:** Ultra-Reliable Mode + iptables-persistent + monitoring
- Fail-safe required by design
- Graceful degradation essential
- Alert on any firewall failure

---

## Testing Your Configuration

### Test 1: firewalld Stop

```bash
# With all protections in place
sudo systemctl stop firewalld

# Verify protection
curl -m 5 http://$(hostname -I | awk '{print $1}'):8123
# Expected: Connection refused or timeout (if DROP)
# NOT expected: Home Assistant responds (FAILURE)
```

### Test 2: firewalld Disable + Reboot

```bash
# Simulate firewalld failure
sudo systemctl disable firewalld
sudo reboot

# After reboot, verify:
systemctl status firewalld
# Should be: inactive (dead)

iptables -t nat -L DOCKER-BLOCK
# With iptables-persistent: ✅ Chain exists
# Without: ❌ No chain/target/match by that name

# Test access from external device
curl -m 5 http://SERVER_IP:8123
# With iptables-persistent: Connection refused (✅ GOOD)
# Without: Home Assistant responds (❌ EXPOSED)
```

### Test 3: Configuration Corruption

```bash
# Break firewalld config
sudo echo "INVALID_SYNTAX" >> /etc/firewalld/firewalld.conf

# Try to start
sudo systemctl start firewalld
# Expected: Job for firewalld.service failed

# Verify fallback protection
iptables -t nat -L DOCKER-BLOCK
# With iptables-persistent: ✅ Rules present
# Without: ❌ Nothing
```

---

## Conclusion

### Key Takeaways

1. **firewalld alone is NOT sufficient** for fail-safe operation on public-facing systems
2. **iptables-persistent provides critical boot-time protection** when firewalld fails to start
3. **Defense in Depth is recommended** for cloud/VPS deployments
4. **Home networks can use firewalld only** due to router NAT protection

### Decision Matrix

```
Are you on a public IP (VPS/cloud)?
    ├─ YES → MANDATORY: Add iptables-persistent
    └─ NO → Home network behind NAT
        ├─ Critical services (security, medical)? 
        │   └─ YES → RECOMMENDED: Add iptables-persistent
        └─ NO → Standard Mode (firewalld only) sufficient
```

### Implementation Priority

**Phase 1 (Essential):**
1. Configure firewalld with Standard Mode (direct.xml + DROP rule)
2. Test normal operation
3. Test firewalld stop scenario

**Phase 2 (Hardening for Cloud/VPS):**
1. Install iptables-persistent
2. Generate bootstrap rules from working firewalld config
3. Test firewalld failure scenario
4. Document rollback procedure

**Phase 3 (Monitoring):**
1. Add systemd alerts for firewalld failures
2. Integrate with Home Assistant notifications
3. Set up automated testing

---

## See Also

- [SECURITY-MODES.md](SECURITY-MODES.md) - Detailed comparison of Standard/Ultra-Reliable/Minimal modes
- [DOCKER-BLOCK-EXPLAINED.md](DOCKER-BLOCK-EXPLAINED.md) - Technical deep dive into NAT interception
- [UNDERSTANDING-DENY.md](UNDERSTANDING-DENY.md) - Why two-layer security matters
