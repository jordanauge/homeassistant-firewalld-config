# Security Model

Understanding how this configuration secures your Docker containers.

## Core Security Guarantee: Order-Independence

**Problem**: Docker manipulates iptables directly, often bypassing firewall rules depending on service restart order.

**Solution**: This configuration uses **NAT table PREROUTING interception** at **priority 0**, ensuring our rules are ALWAYS evaluated first, regardless of when Docker or firewalld starts/restarts.

### How It Works

```
Incoming Packet
    ↓
[PREROUTING chain - priority 0]  ← OUR RULES (DOCKER-BLOCK)
    ↓
[Docker's rules - priority 1+]   ← Docker adds rules here
    ↓
[Container]
```

**Key insight**: Priority 0 in PREROUTING means "evaluate before everything else". Docker cannot insert rules before us.

### Technical Proof

```bash
# View NAT PREROUTING chain
sudo iptables -t nat -L PREROUTING -n -v --line-numbers
```

Output:

```
Chain PREROUTING (policy ACCEPT)
num  target     prot opt source    destination
1    DOCKER-BLOCK  all  --  0.0.0.0/0  0.0.0.0/0  ADDRTYPE match dst-type LOCAL
2    DOCKER     all  --  0.0.0.0/0  0.0.0.0/0  ADDRTYPE match dst-type LOCAL
```

Rule 1 (DOCKER-BLOCK) is evaluated BEFORE rule 2 (DOCKER). Always.

## Defense in Depth

The configuration implements multiple security layers:

### Layer 1: Explicit Whitelist

**Default**: All Docker ports blocked.

**Allow**: Only explicitly whitelisted ports from specified source networks.

```xml
<!-- Without explicit rule, port is blocked -->
-s 192.168.1.0/24 -p tcp -m tcp --dport 8123 -j DOCKER
```

### Layer 2: Source IP Filtering

**Restrict by network**:

```xml
<!-- Only local network can access -->
-s 192.168.1.0/24 ...
```

Ports are NOT exposed to the internet, even if Docker publishes them on 0.0.0.0.

### Layer 3: Rate Limiting

**Prevent abuse**:

```xml
<!-- Track connection attempts -->
-m recent --set --name HA_LIMIT

<!-- Block after 20 attempts in 60 seconds -->
-m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT -j DROP
```

### Layer 4: Logging

**Audit trail**:

```xml
<!-- Log violations before dropping -->
-j LOG --log-prefix "HA_RATE_LIMIT: "
```

### Layer 5: Inter-Container Isolation

**Default**: Containers cannot talk to each other.

**Allow**: Only same-subnet communication (if needed).

```xml
<rule ipv="ipv4" table="filter" chain="DOCKER-USER" priority="1">
  -i docker0 -o docker0 -j DROP
</rule>
```

## Threat Model

### What This Configuration Protects Against

| Threat | Protection | How |
|--------|------------|-----|
| **Port scanning** | ✅ Blocks | Ports not in whitelist return no response |
| **Brute force** | ✅ Mitigates | Rate limiting blocks after threshold |
| **Unauthorized access** | ✅ Blocks | Source IP filtering |
| **Container escape** | ⚠️ Helps | Inter-container isolation limits lateral movement |
| **DDoS** | ⚠️ Helps | Rate limiting per port |
| **Zero-day in exposed service** | ❌ Limited | Application-level vulnerabilities require additional controls |

### What It Does NOT Protect Against

- **Compromised container**: If an attacker gains shell access to a container, they're inside your Docker network
- **Application vulnerabilities**: Firewall can't fix bugs in Home Assistant, PostgreSQL, etc.
- **Insider threats**: Local network users can access services (by design)
- **Physical access**: Console/keyboard access bypasses firewall

**Mitigation**: Use AppArmor/SELinux for container confinement, keep applications updated, implement authentication.

## Security Requirements Met

### Critical Requirements

✅ **CR-1**: Block external access to Docker ports (unless explicitly allowed)
- Implementation: Default DROP in DOCKER-BLOCK chain

✅ **CR-2**: Allow local network access to whitelisted services
- Implementation: Source IP filtering (`-s 192.168.1.0/24`)

✅ **CR-3**: Order-independence (works regardless of restart order)
- Implementation: PREROUTING priority 0

✅ **CR-4**: Rate limiting per service
- Implementation: `recent` module with configurable thresholds

✅ **CR-5**: Audit logging
- Implementation: LOG rules before DROP/REJECT

### High Priority Requirements

✅ **HP-1**: Zone-based security (public, docker, trusted)
- Implementation: firewalld zones with appropriate targets

✅ **HP-2**: Inter-container isolation
- Implementation: DOCKER-USER rules

✅ **HP-3**: IPv6 support
- Implementation: Parallel IPv6 chains

✅ **HP-4**: Minimal performance impact
- Implementation: Netfilter operates at kernel level, negligible overhead

## Comparison with Alternatives

### vs. Docker's --iptables=false

**Docker approach**: Disable Docker's iptables manipulation entirely.

**Problems**:
- Breaks port publishing (`-p 8123:8123` no longer works)
- Requires manual iptables rules for EVERY container
- No automatic cleanup when containers stop

**Our approach**: Keep Docker's convenience, add security layer on top.

### vs. External Firewall (cloud provider, router)

**External approach**: Configure cloud/router firewall.

**Problems**:
- Protects only against internet threats
- Local network still has full access
- No rate limiting
- No per-service granularity

**Our approach**: Host-based firewall protects against local threats too.

### vs. Docker Network Plugins (Calico, Weave)

**Plugin approach**: Replace Docker networking entirely.

**Problems**:
- Complex setup (Kubernetes-level complexity)
- Breaks Home Assistant add-on networking model
- Overkill for single-host setup

**Our approach**: Works with standard Docker networking.

## Attack Scenarios

### Scenario 1: Internet Port Scan

**Attack**: Attacker scans your public IP for open Docker ports.

**Defense**:
1. DOCKER-BLOCK chain matches packet
2. No explicit rule for attacker's IP (not in 192.168.1.0/24)
3. Packet hits fallback LOG rule
4. Packet returned to PREROUTING (RETURN), Docker's rules never see it
5. No response sent (port appears closed)

**Result**: ✅ Blocked, logged

### Scenario 2: Brute Force from Local Network

**Attack**: Compromised local device attempts password guessing.

**Defense**:
1. First 19 attempts: Allowed (legitimate use case)
2. 20th attempt in 60 seconds: Triggers rate limit
3. Logged with "RATE_LIMIT" prefix
4. Dropped for remainder of 60-second window
5. Automatic reset after window expires

**Result**: ⚠️ Limited damage, logged

### Scenario 3: Container Escape

**Attack**: Attacker exploits vulnerability, gains shell in Container A, attempts to attack Container B.

**Defense**:
1. DOCKER-USER chain blocks inter-container traffic by default
2. Only same-subnet communication allowed (for legitimate use)
3. No direct access to host

**Result**: ⚠️ Lateral movement limited (but not prevented entirely)

**Recommendation**: Use AppArmor profiles for complete container isolation.

## Best Practices

### 1. Principle of Least Privilege

- **Start restrictive**: Allow only your local network initially
- **Expand gradually**: Add sources/services as needed
- **Review regularly**: Remove unused rules quarterly

### 2. Monitor Logs

```bash
# Daily check for blocked attempts
sudo journalctl | grep DOCKER_EXTERNAL_BLOCKED | tail -50

# Weekly analysis
sudo journalctl --since "1 week ago" | grep RATE_LIMIT | wc -l
```

### 3. Test Changes

```bash
# Use --timeout for safe testing (auto-revert after 5 min)
sudo firewall-cmd --timeout=300 --reload
```

### 4. Defense in Depth

- **Application authentication**: Don't rely on firewall alone
- **TLS/SSL**: Encrypt traffic even on local network
- **Regular updates**: Patch vulnerabilities quickly
- **Backups**: Prepare for worst case

### 5. Incident Response Plan

1. **Detect**: Monitor logs daily
2. **Isolate**: Add attacker IP to DROP zone
3. **Investigate**: Analyze logs, check for compromise
4. **Remediate**: Update rules, patch vulnerabilities
5. **Document**: Record incident for future reference

## Compliance Considerations

This configuration helps with (but does not guarantee):

- **PCI-DSS**: Network segmentation requirement
- **HIPAA**: Access control and audit logging
- **ISO 27001**: Information security controls
- **CIS Benchmarks**: Linux security hardening

**Note**: Compliance requires additional controls beyond firewall (encryption, authentication, backups, etc.).

## Limitations

- **Not a replacement for application security**: Firewall cannot fix vulnerable code
- **Local network trust**: All local users can access services (by design)
- **No intrusion detection**: This is filtering only, not IDS/IPS
- **No content inspection**: Cannot detect malicious payloads in allowed traffic

**Mitigation**: Combine with Suricata/Snort (IDS), Fail2ban, WAF for web services.

## Audit Recommendations

### Monthly

- Review rate limit logs
- Check for unusual access patterns
- Verify no unauthorized rule changes

### Quarterly

- Review all whitelist rules (remove unused)
- Test blocked ports (external scan)
- Update rate limits based on usage

### Annually

- Full security audit
- Penetration testing
- Update threat model

## See Also

- [Installation Guide](INSTALLATION.md)
- [Zone Configuration](ZONES.md)
- [Adding Services](SERVICES.md)
- [Troubleshooting](TROUBLESHOOTING.md)
- [Advanced Features](ADVANCED.md)
