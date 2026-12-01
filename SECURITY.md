# Security

Please report security problems privately through GitHub: the repository's **Security** tab, "Report a vulnerability". Do not open a public issue for them.

How the plugin handles the one secret it uses, the Mattermost bot token:
- The token lives only in a file on the Redmine server, never in the database, the repository or the logs.
- The plugin settings hold only the file's path and the server address. The file is used only if it is a plain file of at most 200 bytes holding a Mattermost token, so the settings page cannot be used to send another server file elsewhere.
- A second line in the token file pins the server address: the token is then never sent anywhere else, even if an administrator changes the address in the settings.
- Failed deliveries are logged with the token blanked out.
