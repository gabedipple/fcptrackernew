#include "cproc.h"
#include <libproc.h>
#include <sys/proc_info.h>
#include <stdlib.h>
#include <string.h>

size_t cproc_open_paths(int pid, char *out, size_t outsize) {
    int bufsize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (bufsize <= 0) return 0;
    struct proc_fdinfo *fds = malloc((size_t)bufsize);
    if (!fds) return 0;
    bufsize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, bufsize);
    int n = bufsize / (int)PROC_PIDLISTFD_SIZE;
    size_t used = 0;
    for (int i = 0; i < n; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_VNODE) continue;
        struct vnode_fdinfowithpath vi;
        int r = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &vi, PROC_PIDFDVNODEPATHINFO_SIZE);
        if (r != PROC_PIDFDVNODEPATHINFO_SIZE) continue;
        size_t len = strnlen(vi.pvip.vip_path, sizeof(vi.pvip.vip_path));
        if (len == 0 || used + len + 1 >= outsize) continue;
        memcpy(out + used, vi.pvip.vip_path, len);
        used += len;
        out[used++] = '\n';
    }
    free(fds);
    return used;
}
