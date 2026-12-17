# Run Erelia Account Server on Windows

The current account gateway uses Go, Keycloak and PostgreSQL. The old Python
service is retained only for legacy integration fixtures.

1. Extract the complete Windows gateway ZIP. Stop a running gateway with Ctrl+C.
2. Run `Unblock-File .\install.ps1`, then `.\install.ps1 -MailMode Smtp`.
   Follow the prompts for a verified sender and an authenticated TLS SMTP relay.
   Use `-MailMode Mailpit` to receive test messages locally instead.
3. Keep the terminal open. Docker Desktop may require first-run setup or restart.
4. Sign in with the Erelia Client. Email verification links are local during
   development; open them on this PC.
5. On later starts, run `.\install.ps1` again; existing data is retained.
   Use `-ConfigureMail` to update SMTP. Never delete the database or credentials
   to fix account problems.

See [OIDC gateway deployment](../../applications/account_server/OIDC.md) for
further details, including public HTTPS deployment and remembered sessions.
