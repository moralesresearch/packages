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
 * only for the caller's own account, one try at a time, and waits after a
 * wrong password. It becomes root entirely, so that the caller cannot stop it
 * to skip that wait. An account without a password opens with any answer, and
 * an expired password still opens the session it belongs to.
 */
#include <sys/types.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <security/pam_appl.h>
#include <fcntl.h>
#include <pwd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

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

/* Nothing the caller set up may end or disturb us, or keep PAM from writing. */
static int
become_root(void)
{
	static const int sigs[] = { SIGALRM, SIGHUP, SIGINT, SIGQUIT, SIGTERM,
	    SIGTSTP, SIGTTIN, SIGTTOU, SIGPIPE, SIGUSR1, SIGUSR2, SIGXCPU, SIGXFSZ };
	static char *none[] = { NULL };
	struct rlimit all = { RLIM_INFINITY, RLIM_INFINITY }, no = { 0, 0 }, files = { 256, 256 };
	sigset_t empty;
	size_t i;
	int fd;

	if (setuid(0) != 0 || getuid() != 0)
		return (-1);
	(void) alarm(0);
	for (i = 0; i < sizeof (sigs) / sizeof (sigs[0]); i++)
		(void) signal(sigs[i], SIG_IGN);
	(void) signal(SIGCHLD, SIG_DFL);
	(void) sigemptyset(&empty);
	(void) sigprocmask(SIG_SETMASK, &empty, NULL);
	if (setrlimit(RLIMIT_FSIZE, &all) != 0 || setrlimit(RLIMIT_CPU, &all) != 0 ||
	    setrlimit(RLIMIT_DATA, &all) != 0 || setrlimit(RLIMIT_AS, &all) != 0 ||
	    setrlimit(RLIMIT_NOFILE, &files) != 0 || setrlimit(RLIMIT_CORE, &no) != 0)
		return (-1);
	environ = none;
	(void) umask(077);
	do {					/* 0, 1 and 2 are open */
		if ((fd = open("/dev/null", O_RDWR)) < 0)
			return (-1);
	} while (fd <= 2);
	closefrom(3);
	return (chdir("/"));
}

/*
 * Holds a lock until we exit, so that guesses cannot run side by side. Gives
 * up after ten seconds: nobody but root can stop us now.
 */
static int
one_at_a_time(uid_t uid)
{
	struct flock lock = { .l_type = F_WRLCK, .l_whence = SEEK_SET };
	const struct timespec tenth = { 0, 100000000 };
	char path[64];
	int fd, i;

	(void) snprintf(path, sizeof (path), "/var/run/check-password.%lu", (unsigned long)uid);
	if ((fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW, 0600)) < 0)
		return (-1);
	for (i = 0; i < 100; i++) {
		if (fcntl(fd, F_SETLK, &lock) == 0)
			return (0);
		(void) nanosleep(&tenth, NULL);
	}
	return (-1);
}

int
main(int argc, char **argv)
{
	struct pam_conv conv = { answer, NULL };
	pam_handle_t *pam;
	struct passwd *pw;
	char *user;
	uid_t uid = getuid();
	size_t len = 0;
	ssize_t got;
	int rc;

	/* The service is always ours, whatever the caller says. */
	if (argc != 3 || (pw = getpwnam(argv[2])) == NULL ||
	    pw->pw_uid != uid || (user = strdup(pw->pw_name)) == NULL)
		return (2);

	while (len < sizeof (password) - 1 &&
	    (got = read(STDIN_FILENO, password + len, sizeof (password) - 1 - len)) > 0)
		len += got;
	if (len == sizeof (password) - 1)	/* may be cut off */
		return (2);
	if (become_root() != 0)		/* only now: until here, we can be stopped */
		return (2);

	openlog("gnome-screensaver", LOG_PID, LOG_AUTH);
	if (one_at_a_time(uid) != 0) {
		syslog(LOG_ERR, "cannot lock /var/run/check-password.%lu: %m", (unsigned long)uid);
		return (2);
	}
	if ((rc = pam_start("gnome-screensaver", user, &conv, &pam)) != PAM_SUCCESS) {
		syslog(LOG_ERR, "pam_start: %s", pam_strerror(NULL, rc));
		return (2);
	}
	rc = pam_authenticate(pam, 0);
	explicit_bzero(password, sizeof (password));
	if (rc == PAM_SUCCESS) {
		(void) pam_end(pam, rc);
		return (0);
	}

	syslog(LOG_NOTICE, "the lock screen stays closed for %s: %s", user, pam_strerror(pam, rc));
	(void) pam_end(pam, rc);
	(void) sleep(2);
	return (1);
}
