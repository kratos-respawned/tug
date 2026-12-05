// Clock checks for phase 2, built static so it runs in any container.
//   clocktest now                  realtime as seconds.nanoseconds
//   clocktest loop <n>             ns per clock_gettime(CLOCK_REALTIME) over n calls
//   clocktest timers               absolute realtime deadlines 1 s ahead, wall time each one took
//   clocktest settime              clock_settime(CLOCK_REALTIME) to its own value, prints the result
//   clocktest compare <pid> <pid>  reads realtime in the time namespaces of two processes, A B A
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <mqueue.h>
#include <pthread.h>
#include <sched.h>
#include <semaphore.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

static double seconds(clockid_t clock) {
	struct timespec now;
	clock_gettime(clock, &now);
	return now.tv_sec + now.tv_nsec / 1e9;
}

static struct timespec one_second_ahead(void) {
	struct timespec deadline;
	clock_gettime(CLOCK_REALTIME, &deadline);
	deadline.tv_sec += 1;
	return deadline;
}

static void report(const char *name, double started) {
	printf("%-28s %.3f s\n", name, seconds(CLOCK_MONOTONIC) - started);
}

static void on_alarm(int signal) {}

static void timers(void) {
	double started = seconds(CLOCK_MONOTONIC);
	struct timespec deadline = one_second_ahead();
	clock_nanosleep(CLOCK_REALTIME, TIMER_ABSTIME, &deadline, NULL);
	report("clock_nanosleep TIMER_ABSTIME", started);

	started = seconds(CLOCK_MONOTONIC);
	int timer_fd = timerfd_create(CLOCK_REALTIME, 0);
	struct itimerspec setting = { .it_value = one_second_ahead() };
	timerfd_settime(timer_fd, TFD_TIMER_ABSTIME, &setting, NULL);
	unsigned long long expirations;
	read(timer_fd, &expirations, sizeof expirations);
	report("timerfd TFD_TIMER_ABSTIME", started);

	started = seconds(CLOCK_MONOTONIC);
	signal(SIGALRM, on_alarm);
	timer_t timer;
	timer_create(CLOCK_REALTIME, NULL, &timer);
	setting.it_value = one_second_ahead();
	timer_settime(timer, TIMER_ABSTIME, &setting, NULL);
	pause();
	report("timer_settime TIMER_ABSTIME", started);

	started = seconds(CLOCK_MONOTONIC);
	pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
	pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
	pthread_mutex_lock(&mutex);
	deadline = one_second_ahead();
	pthread_cond_timedwait(&condition, &mutex, &deadline);
	report("pthread_cond_timedwait", started);

	started = seconds(CLOCK_MONOTONIC);
	sem_t semaphore;
	sem_init(&semaphore, 0, 0);
	deadline = one_second_ahead();
	sem_timedwait(&semaphore, &deadline);
	report("sem_timedwait", started);

	started = seconds(CLOCK_MONOTONIC);
	struct mq_attr attributes = { .mq_maxmsg = 1, .mq_msgsize = 8 };
	mqd_t queue = mq_open("/clocktest", O_CREAT | O_RDWR, 0600, &attributes);
	char message[8];
	deadline = one_second_ahead();
	mq_timedreceive(queue, message, sizeof message, NULL, &deadline);
	mq_unlink("/clocktest");
	report("mq_timedreceive", started);
}

static double read_in_namespace(const char *pid) {
	char path[64];
	snprintf(path, sizeof path, "/proc/%s/ns/time", pid);
	int namespace = open(path, O_RDONLY);
	if (namespace < 0 || setns(namespace, CLONE_NEWTIME) < 0) {
		perror(path);
		exit(1);
	}
	close(namespace);
	return seconds(CLOCK_REALTIME);
}

int main(int argc, char **argv) {
	const char *mode = argc > 1 ? argv[1] : "now";
	if (!strcmp(mode, "now")) {
		printf("%.6f\n", seconds(CLOCK_REALTIME));
	} else if (!strcmp(mode, "loop") && argc == 3) {
		long count = atol(argv[2]);
		struct timespec now;
		double started = seconds(CLOCK_MONOTONIC);
		for (long i = 0; i < count; i++) clock_gettime(CLOCK_REALTIME, &now);
		printf("%.2f ns per call\n", (seconds(CLOCK_MONOTONIC) - started) * 1e9 / count);
	} else if (!strcmp(mode, "timers")) {
		timers();
	} else if (!strcmp(mode, "settime")) {
		struct timespec now;
		clock_gettime(CLOCK_REALTIME, &now);
		int result = clock_settime(CLOCK_REALTIME, &now);
		printf("clock_settime: %s\n", result ? strerror(errno) : "ok");
	} else if (!strcmp(mode, "compare") && argc == 4) {
		double a1 = read_in_namespace(argv[2]);
		double b = read_in_namespace(argv[3]);
		double a2 = read_in_namespace(argv[2]);
		printf("A %.6f  B %.6f  A %.6f  B minus mean(A) %.3f ms\n", a1, b, a2, (b - (a1 + a2) / 2) * 1e3);
	} else {
		fprintf(stderr, "usage: clocktest now|loop <n>|timers|settime|compare <pid> <pid>\n");
		return 2;
	}
	return 0;
}
