// Use a different event from the settings notification. Servicing a diagnostic
// request must not run protect(), reset the scheduler or update its journal.
static int requestSnapshot(void) {
    if (!SFTarget()) { puts("机型或系统版本不匹配"); return 1; }
    NSString *revision=SFRevision(SFRead(SFConfigPath,501));
    NSString *old=SFRead(SFProbeFile,0)[@"generation"];
    if (notify_post(SFProbeEvent)!=NOTIFY_STATUS_OK) { puts("发送采样请求失败"); return 1; }
    for (int i=0;i<25;i++) {
        usleep(200000);
        @autoreleasepool {
            NSDictionary *r=SFRead(SFProbeFile,0);
            NSString *generation=r[@"generation"],*text=r[@"text"];
            if ([r[@"build"] isEqual:@"RH10"] && [generation isKindOfClass:NSString.class] && ![generation isEqual:old] &&
                [text isKindOfClass:NSString.class]) {
                if (![revision isEqual:r[@"revision"]] || ![revision isEqual:SFRevision(SFRead(SFConfigPath,501))]) {
                    puts("采样期间配置变化，请重新检查"); return 1;
                }
                puts(text.UTF8String);
                return [r[@"scanFailed"] boolValue] ? 1:0;
            }
        }
    }
    puts("5 秒内未收到新的采样回执。请用 swapfixd --status 检查服务版本及更新时间。");
    return 1;
}
static BOOL consumeEvent(struct pollfd *e) {
    if (!(e->revents&POLLIN)) return NO;
    uint32_t token;
    return read(e->fd,&token,sizeof(token))==(ssize_t)sizeof(token);
}
static void waitCycle(int *fd, int *probe, int seconds) {
    static NSTimeInterval lastSnapshot=-10;
    static BOOL pendingSample;
    NSTimeInterval end=NSProcessInfo.processInfo.systemUptime+seconds;
    while (!stopping) {
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        if (pendingSample && now-lastSnapshot>=2) {
            @autoreleasepool {
                pendingSample=NO;
                lastSnapshot=now;
                NSDictionary *r=snapshotPayload(SFRead(SFConfigPath,501));
                if (!SFWrite(SFProbeFile,r,0644)) fprintf(stderr,"snapshot write failed\n");
            }
            continue;
        }
        NSTimeInterval left=end-now;
        if (left<=0) break;
        // Coalesce rapid taps until the next permitted sample without resetting
        // the normal policy deadline, even when the cycle ends while waiting.
        if (pendingSample) left=MIN(left,lastSnapshot+2-now);
        struct pollfd events[2]={{*fd,POLLIN,0},{*probe,POLLIN,0}};
        int n=poll(events,2,(int)(left*1000)+1);
        if (!n) continue;
        if (n<0) {
            if (errno==EINTR) continue;
            if (!stopping) sleep(3);
            break;
        }
        if (events[1].revents) {
            if (!consumeEvent(&events[1])) { *probe=-1; break; }
            else pendingSample=YES;
        }
        if (events[0].revents) {
            if (!consumeEvent(&events[0])) *fd=-1;
            if (!stopping) sleep(1);
            break;
        }
    }
}
