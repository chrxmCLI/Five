# Reporting a security issue

For token exposure, cross-account data, unsafe article content or other sensitive issues, use **Security → Report a vulnerability** on GitHub if available. If private reporting is unavailable, open a public issue asking for a private contact channel without including any details of the vulnerability.

In the private report, include a revision, iOS version, reproduction steps with synthetic data, and the impact. Never send live tokens, server backups or personal feeds. If a token was exposed, revoke it in the Read web app.

## Data boundaries

- The main app stores the HTTPS origin and token together in a device-only Keychain item after a successful sync. Authenticated requests reject redirects.
- Five excludes its local ReadCache directory from device backups. It holds the server address, feed list, article text, pictures and pending edits. Sync before signing out, resetting a damaged connection or moving to a new phone. A backup cannot restore pending edits.
- If the saved connection cannot be decoded, Settings offers a manual reset. It removes the local library and saved connection after confirmation. A temporarily locked Keychain only triggers a retry after unlocking.
- The widget can display article titles and sources on a locked screen. The share extension passes a web address to the app. Neither extension receives the token.
- Summary requests go to your Read server. Its AI configuration determines which provider processes the article.
