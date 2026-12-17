/* Link only into the direct Unbound. Inspect the final wire TTL on all paths. */
#include "config.h"
#include "util/data/msgencode.h"
#include "util/data/msgreply.h"
#include "sldns/sbuffer.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <string.h>

#define ARGS struct query_info* q, struct reply_info* rep, uint16_t id, \
 uint16_t flags, sldns_buffer* pkt, time_t now, int cached, struct regional* r, \
 uint16_t size, struct edns_data* edns, int dnssec, int secure
int __real_reply_info_answer_encode(ARGS);

static int publish(const uint8_t *wire, size_t len) {
    struct sockaddr_un a = {.sun_family=AF_UNIX};
    struct timeval limit = {.tv_sec=0, .tv_usec=300000};
    char result = 0;
    int fd = socket(AF_UNIX, SOCK_SEQPACKET|SOCK_CLOEXEC, 0);
    if(fd < 0) return 0;
    strcpy(a.sun_path, "/run/rpi-awg-map/reply.sock");
    if(setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&limit,sizeof(limit))==0 &&
       setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&limit,sizeof(limit))==0 &&
       connect(fd,(struct sockaddr*)&a,sizeof(a))==0 &&
       send(fd,wire,len,MSG_NOSIGNAL)==(ssize_t)len &&
       recv(fd,&result,1,0)==1 && result=='1') {
        close(fd);
        return 1;
    }
    close(fd);
    return 0;
}

int __wrap_reply_info_answer_encode(ARGS) {
    if(!__real_reply_info_answer_encode(q,rep,id,flags,pkt,now,cached,r,size,edns,dnssec,secure))
        return 0;
    const uint8_t *wire = sldns_buffer_begin(pkt);
    size_t len = sldns_buffer_limit(pkt);
    if(q->qtype!=1 || q->qclass!=1 || len<12 || (wire[2]&2) ||
       (wire[3]&15) || !(wire[6]|wire[7])) return 1;
    if(rep->security==sec_status_bogus || rep->security==sec_status_secure_sentinel_fail)
        return 0;
    return publish(wire,len);
}
