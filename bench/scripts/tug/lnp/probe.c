// Usage: probe <log> <gateway> <vm> <port>   What macOS lets this process do on the VM network: connect
// out to the VM (plain, scoped to the bridge with IP_BOUND_IF, bound to the gateway address) and take a
// connection the VM opens to it (listening on every address, then on the gateway address). Each
// connection taken reads to the end, sends 2 GiB back, and logs both rates. Run from a shell and as a
// launchd agent.
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static FILE *out;

static double now(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }

static struct sockaddr_in address(const char *host, int port) {
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(port)};
    inet_pton(AF_INET, host, &a.sin_addr);
    return a;
}

static unsigned bridge_of(const char *gateway) {
    struct ifaddrs *all, *one; unsigned index = 0;
    getifaddrs(&all);
    for (one = all; one; one = one->ifa_next)
        if (one->ifa_addr && one->ifa_addr->sa_family == AF_INET &&
            ((struct sockaddr_in *)one->ifa_addr)->sin_addr.s_addr == inet_addr(gateway))
            index = if_nametoindex(one->ifa_name);
    freeifaddrs(all);
    return index;
}

static void connect_out(const char *what, const char *gateway, const char *vm, int port, int scoped, int bound) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (scoped) { unsigned index = bridge_of(gateway); setsockopt(s, IPPROTO_IP, IP_BOUND_IF, &index, sizeof index); }
    if (bound) { struct sockaddr_in from = address(gateway, 0); bind(s, (struct sockaddr *)&from, sizeof from); }
    struct sockaddr_in to = address(vm, port);
    int r = connect(s, (struct sockaddr *)&to, sizeof to);
    fprintf(out, "connect out, %s: %s\n", what, r ? strerror(errno) : "ok"); fflush(out);
    close(s);
}

static void take_one(const char *what, const char *listen_on, int port) {
    int s = socket(AF_INET, SOCK_STREAM, 0), yes = 1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    struct sockaddr_in on = address(listen_on, port);
    if (bind(s, (struct sockaddr *)&on, sizeof on) || listen(s, 8)) { fprintf(out, "listen, %s: %s\n", what, strerror(errno)); fflush(out); return; }
    fprintf(out, "listening, %s, port %d\n", what, port); fflush(out);
    struct pollfd p = {.fd = s, .events = POLLIN};
    if (poll(&p, 1, 30000) <= 0) { fprintf(out, "connection in, %s: none in 30 s\n", what); fflush(out); close(s); return; }
    int c = accept(s, NULL, NULL);
    char *buffer = malloc(1 << 20); long total = 0, n; double start = now();
    while ((n = read(c, buffer, 1 << 20)) > 0) total += n;
    double took = now() - start;
    fprintf(out, "connection in, %s: ok, %ld bytes in %.2f s, %.2f Gbit/s\n", what, total, took, total * 8 / 1e9 / took); fflush(out);
    memset(buffer, 0, 1 << 20); start = now();
    for (int i = 0; i < 2048; i++)
        for (long done = 0; done < 1 << 20; done += n)
            if ((n = write(c, buffer + done, (1 << 20) - done)) <= 0) { fprintf(out, "send back, %s: %s\n", what, strerror(errno)); fflush(out); i = 2048; break; }
    shutdown(c, SHUT_WR); read(c, buffer, 1); took = now() - start;
    fprintf(out, "send back over the same connection, %s: 2 GiB in %.2f s, %.2f Gbit/s\n", what, took, 16 * 1.073741824 / took); fflush(out);
    close(c); close(s);
}

int main(int argc, char **argv) {
    out = fopen(argv[1], "a");
    const char *gateway = argv[2], *vm = argv[3]; int port = atoi(argv[4]);
    fprintf(out, "== pid %d, parent %d\n", getpid(), getppid());
    connect_out("plain", gateway, vm, port, 0, 0);
    connect_out("scoped to the bridge (IP_BOUND_IF)", gateway, vm, port, 1, 0);
    connect_out("bound to the gateway address", gateway, vm, port, 0, 1);
    connect_out("to the Mac's own gateway address", gateway, gateway, port + 1, 0, 0);
    take_one("on every address", "0.0.0.0", port + 1);
    take_one("on the gateway address", gateway, port + 2);
    fprintf(out, "== done\n"); fclose(out);
    return 0;
}
