# Security Testing Suite

This directory contains automated security tests to verify your firewall configuration and identify vulnerabilities.

## Tests Included

### 1. IPv6 Bypass Test (`test-ipv6-bypass.sh`)

**Tests for:** CRITICAL vulnerability where IPv6 traffic bypasses firewall

**Attack scenario:**
```bash
# Attacker uses IPv6 to bypass IPv4-only firewall
curl -6 http://[your-ipv6]:9000  # Access Portainer without protection!
```

**What it checks:**
- IPv6 DOCKER-BLOCK chain exists
- PREROUTING intercepts IPv6 traffic
- DROP rule present for IPv6
- Rule parity between IPv4 and IPv6
- Actual bypass attempt simulation

**Run:**
```bash
sudo ./test-ipv6-bypass.sh
```

**Expected result:**
- ✓ ALL TESTS PASSED = IPv6 properly protected
- ❌ TESTS FAILED = Immediate fix required (see SECURITY-REVIEW.md P0)

### 2. Boot Failure Test (`test-boot-failure.sh`)

**Tests for:** CRITICAL vulnerability where firewalld failure leaves system unprotected

**Attack scenario:**
```
System boots → firewalld fails to start → No firewall rules → Full exposure
```

**What it checks:**
- Bootstrap rules installed (iptables-persistent)
- Protection persists when firewalld stopped
- Simulates firewalld masked (boot failure)
- Verifies rule quality (DROP, rate limiting, etc.)
- Service load order

**Run:**
```bash
sudo ./test-boot-failure.sh
```

**Expected result:**
- ✓ ALL TESTS PASSED = Bootstrap protection working
- ❌ NO BOOTSTRAP PROTECTION = Install iptables-persistent (see examples/)

**Warning:** This test temporarily stops and masks firewalld. It will restore the original state automatically.

### 3. Rate Limiting Test (`test-rate-limiting.sh`)

**Tests for:** Insufficient rate limiting allowing brute force attacks

**Attack scenario:**
```
Attacker: 180 SSH attempts/hour (3/min allowed)
Result: Eventually guesses password
```

**What it checks:**
- Connection limits configured
- Rate limiting for critical services
- Actual rate limit enforcement
- fail2ban integration

**Run:**
```bash
sudo ./test-rate-limiting.sh
```

### 4. Logging Test (`test-logging.sh`)

**Tests for:** Missing logging preventing forensic analysis

**What it checks:**
- LOG rules present before DROP
- Kernel logging enabled
- Log file accessibility
- Log rotation configured
- fail2ban filter compatibility

**Run:**
```bash
sudo ./test-logging.sh
```

## Running All Tests

```bash
# Run complete security test suite
sudo ./run-all-tests.sh

# Or individually
sudo ./test-ipv6-bypass.sh
sudo ./test-boot-failure.sh
sudo ./test-rate-limiting.sh
sudo ./test-logging.sh
```

## Test Results Interpretation

### All Green ✓

```
✓ ALL TESTS PASSED
Your firewall properly protects both IPv4 and IPv6 traffic
Attack vector: IPv6 bypass - MITIGATED
```

**Action:** No immediate action required. Re-run tests after configuration changes.

### Critical Failures ❌

```
❌ CRITICAL: Your firewall has IPv6 protection gaps
Attack vector: IPv6 bypass - OPEN

Immediate actions:
1. Update direct.xml with IPv6 rules
2. OR disable IPv6 system-wide
3. Reload firewalld
4. Re-run this test
```

**Action:** Fix immediately. Production systems should not run with critical failures.

### Warnings ⚠️

```
⚠️  WARNING: No LOG rule for IPv6 (blocks are silent)
```

**Action:** Recommended to fix but not immediately critical. Schedule for maintenance window.

## Security Testing Recommendations

### Before Deployment

Run ALL tests before deploying to production:

```bash
cd tests/security/
sudo ./run-all-tests.sh > test-results-$(date +%Y%m%d).log
```

Review the log for any failures or warnings.

### After Configuration Changes

After editing `direct.xml` or `direct.xml`:

```bash
sudo systemctl reload firewalld
sudo ./test-ipv6-bypass.sh
sudo ./test-logging.sh
```

### Monthly Security Audits

Schedule monthly security audits:

```bash
# Add to cron
0 2 1 * * /path/to/tests/security/run-all-tests.sh | mail -s "Monthly Firewall Security Test" admin@example.com
```

### After Security Updates

After updating firewalld, iptables, or kernel:

```bash
sudo ./run-all-tests.sh
```

Ensure updates didn't break protection.

## Integration with CI/CD

For automated deployments:

```yaml
# .github/workflows/security-test.yml
name: Security Tests
on: [push, pull_request]
jobs:
  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v2
      - name: Run Security Tests
        run: |
          sudo ./tests/security/run-all-tests.sh
```

## Troubleshooting

### Test Hangs on Network Operation

```bash
# Increase timeout in test script
timeout 5 curl http://...  # Change from 2 to 5 seconds
```

### Permission Denied

```bash
# Tests must run as root
sudo ./test-ipv6-bypass.sh
```

### firewalld Not Restored

If test fails and doesn't restore firewalld:

```bash
sudo systemctl unmask firewalld
sudo systemctl start firewalld
sudo systemctl status firewalld
```

### False Positives

If tests fail but you believe your config is correct:

```bash
# Manual verification
sudo iptables -t nat -L DOCKER-BLOCK -n -v
sudo ip6tables -t nat -L DOCKER-BLOCK -n -v

# Check logs
sudo journalctl -u firewalld -n 100
```

## Known Limitations

### Docker Not Running

Tests verify firewall rules exist but can't test actual Docker behavior if Docker isn't running. This is acceptable - the tests verify firewall configuration, not Docker functionality.

### No IPv6 Network

If your network has no IPv6:
- IPv6 bypass test will pass with warning
- This is acceptable if IPv6 is intentionally disabled
- Verify with: `sysctl net.ipv6.conf.all.disable_ipv6`

### Virtual Machines

Some tests may behave differently in VMs:
- Network timeouts may be longer
- Rate limiting may appear stricter
- Adjust timeouts in test scripts if needed

## Contributing

When adding new rules to `direct.xml`:

1. Update tests to verify new rules
2. Run full test suite
3. Document expected behavior
4. Add to test coverage report

## References

- [SECURITY-REVIEW.md](../../SECURITY-REVIEW.md) - Security analysis and priorities
- [FAILURE-MODES.md](../../docs/FAILURE-MODES.md) - Failure scenarios explained
- [examples/iptables-persistent/](../../examples/iptables-persistent/) - Bootstrap rules
- [examples/fail2ban/](../../examples/fail2ban/) - Dynamic blocking

## Support

If tests reveal vulnerabilities:

1. Check [SECURITY-REVIEW.md](../../SECURITY-REVIEW.md) for priority and mitigation
2. Follow action items (P0 = immediate, P1 = high priority, P2 = recommended)
3. Re-run tests after applying fixes
4. Report persistent issues to GitHub repository

## Test Development

To add new security tests:

```bash
# Copy template
cp test-template.sh test-new-vulnerability.sh

# Implement test logic:
# 1. Check for vulnerability
# 2. Simulate attack if safe
# 3. Verify mitigation
# 4. Provide clear fix instructions

# Add to run-all-tests.sh
echo "Running new vulnerability test..."
./test-new-vulnerability.sh || FAILED=$((FAILED + 1))
```

All tests should:
- Run as root (check with `$EUID`)
- Use color output for clarity
- Restore system state (use `trap`)
- Provide actionable fix instructions
- Exit with appropriate code (0 = pass, 1 = fail)
