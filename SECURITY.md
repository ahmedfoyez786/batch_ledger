# Security Policy

## Supported version

Security fixes are made for the latest BatchLedger release.

## Reporting a vulnerability

Please do not publish details of a suspected vulnerability in a public issue.
Use GitHub's private vulnerability reporting for this repository if it is
available. If it is not available, contact the repository owner privately
through GitHub and include:

- the BatchLedger version and Android version;
- steps to reproduce the issue;
- the expected and actual behaviour;
- whether student, guardian, payment, backup, or account data could be exposed.

Do not include real student or guardian data, backup database files, passwords,
signing keys, or OAuth secrets in a report.

## Backup safety

BatchLedger backup `.db` files are not encrypted. Anyone who obtains a backup
file can read the student and payment data inside it. Keep backups private and
protect the Google account or folder where they are stored.
