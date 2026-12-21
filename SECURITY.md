# Security

Report vulnerabilities using the repository's private vulnerability reporting
channel if enabled. Until a public channel is configured, contact the
maintainer privately. Keep credentials, private paths, customer data, and
exploit details out of public issues.

ecc runs the after-init hook for the selected profile. Start ecc from a trusted
checkout and keep the checkout, user profile, and launcher directories writable
only by trusted accounts. Select an isolated browser profile for Playwright
unless you need a dedicated persistent profile. Use disposable data and paths
for testing.
