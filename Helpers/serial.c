#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

static volatile sig_atomic_t done;
static void finish(int sig) { done = sig; }
static speed_t rate(const char *s) {
    if (!strcmp(s,"1200")) return B1200;
    if (!strcmp(s,"2400")) return B2400;
    if (!strcmp(s,"4800")) return B4800;
    if (!strcmp(s,"9600")) return B9600;
    if (!strcmp(s,"19200")) return B19200;
    if (!strcmp(s,"38400")) return B38400;
    if (!strcmp(s,"57600")) return B57600;
    if (!strcmp(s,"115200")) return B115200;
    return 0;
}
static int relay(int from, int to) {
    char buf[4096];
    ssize_t n = read(from,buf,sizeof buf);
    if (n <= 0) return -1;
    for (ssize_t pos=0; pos<n && !done;) {
        ssize_t w = write(to,buf+pos,(size_t)(n-pos));
        if (w<=0) return -1;
        pos+=w;
    }
    return 0;
}
int main(int argc,char **argv) {
    if (argc!=3 || strncmp(argv[1],"/dev/cu.",8) || strchr(argv[1]+8,'/') || !rate(argv[2])) return 2;
    int fd = open(argv[1],O_RDWR|O_NOCTTY|O_NONBLOCK|O_NOFOLLOW);
    if (fd<0) { perror(argv[1]); return 1; }
    struct termios old, tty, port;
    if (ioctl(fd,TIOCEXCL)<0 || fcntl(fd,F_SETFL,0)<0 ||
        tcgetattr(fd,&old)<0 || tcgetattr(0,&tty)<0) { perror("Opening console"); return 1; }
    struct sigaction sa = {0};
    sa.sa_handler=finish;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGHUP,&sa,NULL);
    sigaction(SIGINT,&sa,NULL);
    sigaction(SIGTERM,&sa,NULL);
    port=old;
    cfmakeraw(&port);
    port.c_cflag = CS8 | CLOCAL | CREAD;
    port.c_iflag = 0;
    port.c_cc[VMIN]=1;
    port.c_cc[VTIME]=0;
    if (cfsetspeed(&port,rate(argv[2]))<0 || tcsetattr(fd,TCSANOW,&port)<0) {
        perror("Setting serial speed"); return 1;
    }
    struct termios raw=tty;
    cfmakeraw(&raw);
    if (tcsetattr(0,TCSANOW,&raw)<0) { perror("Terminal"); tcsetattr(fd,TCSANOW,&old); return 1; }
    dprintf(1,"Connected to %s at %s baud, 8N1. Close this tab to disconnect.\r\n",argv[1],argv[2]);
    struct pollfd fds[2]={{0,POLLIN,0},{fd,POLLIN,0}};
    while (!done) {
        int result=poll(fds,2,500);
        if (result<0) break;
        if ((fds[0].revents&POLLIN) && relay(0,fd)) break;
        if ((fds[1].revents&POLLIN) && relay(fd,1)) break;
        if ((fds[0].revents|fds[1].revents)&(POLLERR|POLLNVAL|POLLHUP)) break;
    }
    tcsetattr(fd,TCSANOW,&old);
    tcsetattr(0,TCSANOW,&tty);
    close(fd);
    puts("Serial console disconnected.");
    return 0;
}
