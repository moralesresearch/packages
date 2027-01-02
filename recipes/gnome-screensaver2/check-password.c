/*
 * SPDX-License-Identifier: CDDL-1.0
 * Copyright 2027 Abdon Morales
 *
 * Checks the password of the user who runs it, for the lock screen. On
 * illumos only root can read passwords, and the lock screen runs as the user;
 * without this a locked screen never opens again. Installed setuid root.
 *
 *   check-password SERVICE USER     password on standard input; 0 if right
 *
 * gnome-screensaver calls it like this (src/gs-auth-helper.c). It answers
 * only for the caller's own account, and waits after a wrong password.
 */
#include <security/pam_appl.h>
#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>

static char password[PAM_MAX_RESP_SIZE];

static int
answer(int n, const struct pam_message **msg, struct pam_response **resp, void *data)
{
	struct pam_response *r;
	int i;

	(void) data;
	if (n <= 0 || n > PAM_MAX_NUM_MSG || (r = calloc(n, sizeof (*r))) == NULL)
		return (PAM_CONV_ERR);
	for (i = 0; i < n; i++) {
		if (msg[i]->msg_style == PAM_PROMPT_ECHO_OFF &&
		    (r[i].resp = strdup(password)) == NULL) {
			while (i-- > 0)
				free(r[i].resp);
			free(r);
			return (PAM_CONV_ERR);
		}
	}
	*resp = r;
	return (PAM_SUCCESS);
}

int
main(int argc, char **argv)
{
	struct pam_conv conv = { answer, NULL };
	pam_handle_t *pam;
	struct passwd *pw;
	char *user;
	size_t len = 0;
	ssize_t got;
	int rc;

	/* The service is always ours, whatever the caller says. */
	if (argc != 3 || (pw = getpwuid(getuid())) == NULL ||
	    strcmp(pw->pw_name, argv[2]) != 0 || (user = strdup(pw->pw_name)) == NULL)
		return (2);

	while (len < sizeof (password) - 1 &&
	    (got = read(STDIN_FILENO, password + len, sizeof (password) - 1 - len)) > 0)
		len += got;
	if (len == sizeof (password) - 1)	/* may be cut off */
		return (2);

	openlog("gnome-screensaver", LOG_PID, LOG_AUTH);
	if (pam_start("gnome-screensaver", user, &conv, &pam) != PAM_SUCCESS)
		return (2);
	rc = pam_authenticate(pam, 0);
	(void) pam_end(pam, rc);
	(void) memset(password, 0, sizeof (password));
	if (rc == PAM_SUCCESS)
		return (0);

	syslog(LOG_NOTICE, "wrong password for %s at the lock screen", user);
	(void) sleep(2);
	return (1);
}
