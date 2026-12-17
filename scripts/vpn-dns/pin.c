// Pin Unbound's IPv4 upstream sockets at bind time. No host changes.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <net/if.h>
#include <unistd.h>
int bind(int fd, const struct sockaddr *sa, socklen_t len) {
    int (*original)(int,const struct sockaddr *,socklen_t) = dlsym(RTLD_NEXT,"bind");
    if (!original) _exit(70);
    if (sa && sa->sa_family == AF_INET) {
        const struct sockaddr_in *v4 = (const struct sockaddr_in *)sa;
        // Both listeners are local endpoints. Never exempt an upstream bind.
        if (ntohs(v4->sin_port) == 16532 &&
            (v4->sin_addr.s_addr == htonl(INADDR_LOOPBACK) ||
             v4->sin_addr.s_addr == inet_addr("192.168.8.145")))
            return original(fd,sa,len);
        {
            const char *dev = getenv("LAB_DEV"), *src = getenv("LAB_SRC");
            char actual[IFNAMSIZ] = {0};
            socklen_t n = sizeof(actual);
            if (!dev || !src || inet_addr(src)!=v4->sin_addr.s_addr ||
                setsockopt(fd,SOL_SOCKET,SO_BINDTODEVICE,dev,strlen(dev)+1) ||
                getsockopt(fd,SOL_SOCKET,SO_BINDTODEVICE,actual,&n) ||
                strcmp(dev,actual)) _exit(71);
            static int seen;
            if (!seen++) fprintf(stderr,"verified device %s\n",actual);
        }
    }
    return original(fd,sa,len);
}
