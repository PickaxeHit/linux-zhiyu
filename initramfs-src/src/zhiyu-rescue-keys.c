// SPDX-License-Identifier: GPL-2.0-only
/*
 * Initramfs rescue key watcher for Lenovo TB378FC ("zhiyu").
 *
 * - Press Volume+ 5 times in a row -> reboot to bootloader (fastboot).
 * - Press Volume- 5 times in a row -> run `qsg -s -w` (switch active slot) and reboot.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/input.h>
#include <linux/reboot.h>
#include <poll.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAX_DEVS 16
#define TRIGGER_COUNT 5
#define COMBO_WINDOW_MS 3000

static void klog(const char *fmt, ...)
{
	char buf[256];
	va_list ap;
	int n = snprintf(buf, sizeof(buf), "<6>ZHIYU: RESCUE: ");

	if (n < 0 || (size_t)n >= sizeof(buf))
		return;
	va_start(ap, fmt);
	int m = vsnprintf(buf + n, sizeof(buf) - (size_t)n, fmt, ap);
	va_end(ap);
	if (m < 0)
		return;
	size_t len = (size_t)n + (size_t)m;
	if (len >= sizeof(buf) - 1)
		len = sizeof(buf) - 2;
	buf[len++] = '\n';

	int fd = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
	if (fd >= 0) {
		ssize_t ignored = write(fd, buf, len);
		(void)ignored;
		close(fd);
	}
	ssize_t ignored = write(STDERR_FILENO, buf + 3, len - 3);
	(void)ignored;
}

static long long now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL;
}

static bool has_volume_keys(int fd)
{
	unsigned char bits[(KEY_MAX + 7) / 8];

	memset(bits, 0, sizeof(bits));
	if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(bits)), bits) < 0)
		return false;
	return ((bits[KEY_VOLUMEUP / 8] >> (KEY_VOLUMEUP % 8)) & 1) ||
	       ((bits[KEY_VOLUMEDOWN / 8] >> (KEY_VOLUMEDOWN % 8)) & 1);
}

static size_t open_volume_devices(struct pollfd fds[MAX_DEVS])
{
	glob_t g;
	size_t count = 0;

	if (glob("/dev/input/event*", 0, NULL, &g) != 0)
		return 0;
	for (size_t i = 0; i < g.gl_pathc && count < MAX_DEVS; i++) {
		int fd = open(g.gl_pathv[i], O_RDONLY | O_NONBLOCK | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (has_volume_keys(fd)) {
			fds[count].fd = fd;
			fds[count].events = POLLIN;
			fds[count].revents = 0;
			count++;
		} else {
			close(fd);
		}
	}
	globfree(&g);
	return count;
}

static void reboot_bootloader(void)
{
	klog("Vol+ x%d -> rebooting to bootloader", TRIGGER_COUNT);
	sync();
	syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
		LINUX_REBOOT_CMD_RESTART2, "bootloader");
	klog("bootloader reboot syscall failed: %s", strerror(errno));
}

static void switch_slot_and_reboot(void)
{
	klog("Vol- x%d -> running qsg -s -w and rebooting", TRIGGER_COUNT);
	pid_t pid = fork();
	if (pid < 0) {
		klog("fork failed: %s", strerror(errno));
		return;
	}
	if (pid == 0) {
		char *argv[] = { "/bin/qsg", "-s", "-w", NULL };
		execv(argv[0], argv);
		_exit(127);
	}
	int status = 0;
	while (waitpid(pid, &status, 0) < 0) {
		if (errno != EINTR) {
			klog("waitpid failed: %s", strerror(errno));
			return;
		}
	}
	if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
		klog("qsg -s -w failed (status=%d), aborting reboot",
		     WIFEXITED(status) ? WEXITSTATUS(status) : -1);
		return;
	}
	klog("qsg -s -w succeeded -> rebooting");
	sync();
	reboot(RB_AUTOBOOT);
	klog("reboot failed: %s", strerror(errno));
}

int main(void)
{
	struct pollfd fds[MAX_DEVS];
	size_t nfds = 0;

	for (int attempt = 0; attempt < 20 && nfds == 0; attempt++) {
		nfds = open_volume_devices(fds);
		if (nfds == 0)
			usleep(250000);
	}
	if (nfds == 0) {
		klog("no volume-key input devices found");
		return 1;
	}
	klog("listening on %zu input device(s) (Vol+ x%d: bootloader, Vol- x%d: qsg -s -w + reboot)",
	     nfds, TRIGGER_COUNT, TRIGGER_COUNT);

	unsigned int up_count = 0, down_count = 0;
	long long last_press = 0;

	for (;;) {
		int r = poll(fds, (nfds_t)nfds, -1);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		for (size_t i = 0; i < nfds; i++) {
			if (!(fds[i].revents & POLLIN))
				continue;
			struct input_event ev;
			while (read(fds[i].fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
				if (ev.type != EV_KEY || ev.value != 1)
					continue;
				long long t = now_ms();
				if (last_press && (t - last_press) > COMBO_WINDOW_MS) {
					up_count = 0;
					down_count = 0;
				}
				last_press = t;

				if (ev.code == KEY_VOLUMEUP) {
					down_count = 0;
					up_count++;
					klog("Vol+ (%u/%d) -> bootloader", up_count, TRIGGER_COUNT);
					if (up_count >= TRIGGER_COUNT) {
						up_count = 0;
						reboot_bootloader();
					}
				} else if (ev.code == KEY_VOLUMEDOWN) {
					up_count = 0;
					down_count++;
					klog("Vol- (%u/%d) -> switch slot (qsg -s -w)", down_count, TRIGGER_COUNT);
					if (down_count >= TRIGGER_COUNT) {
						down_count = 0;
						switch_slot_and_reboot();
					}
				}
			}
		}
	}

	for (size_t i = 0; i < nfds; i++)
		close(fds[i].fd);
	return 0;
}
