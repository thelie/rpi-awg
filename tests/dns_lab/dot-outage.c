// Test only: refuse outgoing DoT connections while the marker exists.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <unistd.h>
int connect(int fd, const struct sockaddr *sa, socklen_t len) {
    int (*real_connect)(int,const struct sockaddr *,socklen_t) = dlsym(RTLD_NEXT, "connect");
    if (!real_connect) _exit(70);
    if (sa && sa->sa_family == AF_INET &&
        ntohs(((const struct sockaddr_in *)sa)->sin_port) == 853 &&
        access("refuse-dot", F_OK) == 0) {
        errno = ECONNREFUSED;
        return -1;
    }
    return real_connect(fd, sa, len);
}
