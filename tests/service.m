#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

static SFEntry row;
static uint64_t identity;
static int writes;
static BOOL deny,readDeny,exited;
static int lists;
static NSString *appID(int pid) { return pid==42 ? @"org.example.app" : nil; }
static int fakeInfo(int pid, int flavor, uint64_t arg, void *buf, int size) {
    assert(pid==42 && flavor==17 && size==56);
    memcpy((char *)buf+16,&identity,8);
    return size;
}
static int fakeMem(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    assert(!flags && (!pid || pid==42));
    if (cmd==1) {
        if (!pid) lists++;
        if (pid && exited) { errno=ESRCH; return -1; }
        if (readDeny) { errno=EPERM; return -1; }
        assert(size>=sizeof(row));
        memcpy(buf,&row,sizeof(row));
        return sizeof(row);
    }
    assert(cmd==2 && size==sizeof(SFProperties) && pid==42);
    SFProperties *prop=buf;
    assert(prop->data==row.data);
    if (deny) { errno=EPERM; return -1; }
    writes++;
    row.band=prop->band;
    return 0;
}
int main(void) {
    @autoreleasepool {
        journal=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        bootID=NSUUID.UUID.UUIDString; history=@[];
        memctl=fakeMem; pidinfo=fakeInfo; leases=[NSMutableDictionary dictionary];
        row=(SFEntry){42,0,123,200,1}; identity=99;
        NSArray *selected=@[@"org.example.app"];
        NSDictionary *off=SFPanelConfig(selected,NO);
        NSDictionary *on=SFPanelConfig(selected,YES);
        assert([SFSnapshot(nil) containsString:@"未读到有效配置"]);
        assert([SFSnapshot(SFPanelConfig(@[],NO)) containsString:@"未选择"]);
        assert([SFSnapshot(off) containsString:@"保护关闭"]);
        assert([SFSnapshot(on) containsString:@"符合初筛"]);
        assert(![SFSnapshot(on) containsString:@"org.example"]);
        assert([SFSnapshot(SFPanelConfig(@[@"org.example.other"],NO)) containsString:@"未匹配"]);
        readDeny=YES;
        assert([SFSnapshot(on) containsString:@"读取进程状态失败"]);
        readDeny=NO;
        identity=0;
        assert([SFSnapshot(on) containsString:@"无法核验"]);
        assert([snapshotPayload(on)[@"overview"] containsString:@"未核验 1"]);
        identity=99;
        row.state=0; assert([SFSnapshot(on) containsString:@"未挂起"]);
        row.state=3; assert([SFSnapshot(on) containsString:@"已冻结"]);
        assert([snapshotPayload(on)[@"overview"] containsString:@"其中冻结 1"]);
        row.state=65; assert([SFSnapshot(on) containsString:@"断言"]);
        row.state=9; assert([SFSnapshot(on) containsString:@"其他状态"]);
        row.state=1; row.band=30; assert([SFSnapshot(on) containsString:@"不在空闲档"]);
        row.band=0;
        assert(!writes && !attempted && !leases.count && !lastError && !confirmed);
        puts("RH10 read-only diagnostic cases passed, zero policy calls");
        protect(@[]); protect(@[@"org.example.other"]);
        assert(!writes && !leases.count);
        protect(selected);
        assert(writes==1 && row.band==40 && confirmed==1);
        assert(attempted==1 && [SFSnapshot(on) containsString:@"已有本服务记录"]);
        assert(writes==1 && confirmed==1 && leases.count==1 && attempted==1);
        assert(loadCheckpoint(SFRead(journal,getuid())));
        assert([leases[@"42"][@"phase"] isEqual:@"owned"]);
        assert([snapshotPayload(on)[@"items"] count]==1);
        assert(validJournal(leases) && leases.count==1);
        beginCycle();
        int before=lists;
        reconcile(selected); protect(selected);
        assert(lists==before);
        assert(confirmed==1 && writes==1);
        beginCycle(); reconcile(@[]);
        assert(!leases.count && writes==2 && row.band==0 && restored==1 && restoreAttempts==1);
        assert([history[0][@"code"] isEqual:@"restored"]);
        assert([SFEventText(@{@"events":eventLines()},1) containsString:@"插件已恢复"]);
        beginCycle();
        deny=YES; protect(selected);
        assert(lastError==EPERM && writes==2);
        reconcile(@[]);
        deny=NO; beginCycle(); protect(selected);
        identity++;
        reconcile(@[]);
        assert(!leases.count && writes==3 && [history[0][@"code"] isEqual:@"identity"]);
        beginCycle(); row.band=0; protect(selected); row.band=100;
        reconcile(@[]);
        assert(!leases.count && writes==4 && row.band==100 && [history[0][@"code"] isEqual:@"band"]);
        beginCycle(); row.band=0; row.state=3; protect(selected);
        assert(writes==4);
        row.state=1; protect(selected); row.data++;
        reconcile(@[]);
        assert(!leases.count && writes==5);
        beginCycle();
        row.band=0; protect(selected);
        assert(writes==6);
        NSDictionary *owned=SFRead(journal,getuid());
        beginCycle(); deny=YES; reconcile(@[]);
        assert(leases.count && lastError==EPERM && restoreAttempts==1 && !restored);
        assert(loadCheckpoint(SFRead(journal,getuid())));
        beginCycle(); deny=NO; reconcile(@[]);
        assert(writes==7 && !leases.count && restored==1 && row.band==0);
        beginCycle();
        assert(loadCheckpoint(owned));
        row.band=40;
        bootID=NSUUID.UUID.UUIDString;
        reconcile(@[]);
        assert(!leases.count && writes==7 && [history[0][@"code"] isEqual:@"boot"]);
        NSMutableDictionary *r=[owned[@"records"][@"42"] mutableCopy];
        r[@"phase"]=@"prepared"; r[@"boot"]=bootID;
        NSDictionary *prepared=@{@"format":@4,@"records":@{@"42":r},@"events":@[]};
        assert(loadCheckpoint((@{@"format":@4,@"records":@{},@"events":@[
            @{@"code":@"external",@"slot":@3,@"ts":@1234}]})));
        assert([eventLines()[0][@"label"] containsString:@"旧版记录"]);
        assert(!loadCheckpoint((@{@"format":@6,@"records":@{},@"events":@[]})));
        assert(loadCheckpoint(prepared));
        beginCycle(); reconcile(@[]);
        assert(!leases.count && !confirmed && writes==7 && uncertain==1 && row.band==40);
        [r removeObjectsForKeys:@[@"phase",@"boot",@"slot"]];
        assert(loadCheckpoint(@{@"42":r}));
        beginCycle(); reconcile(@[]);
        assert(uncertain==1 && !leases.count && writes==7 && row.band==40);
        assert(!loadCheckpoint(nil));
        assert(!loadCheckpoint((@{@"format":@4,@"records":@{},@"events":@[@{}]})));
        assert(!validJournal((@{@"42":@{@"id":@1}})));
        beginCycle(); row.band=0;
        journalBlocked=YES; protect(selected); assert(writes==7);
        journalBlocked=NO; protect(selected); assert(writes==8);
        exited=YES; reconcile(@[]);
        assert(!leases.count && writes==8 && [history[0][@"code"] isEqual:@"exited"]);
        exited=NO;
        for (int i=0;i<8;i++) {
            beginCycle(); row.band=0; protect(selected); beginCycle(); reconcile(@[]);
            assert(!leases.count && row.band==0);
        }
        assert(history.count==6 && loadCheckpoint(SFRead(journal,getuid())));
        assert(![eventLines().description containsString:@"org.example"]);
        unsigned stable=0;
        assert(intervalFor(YES,NO,YES,YES,&stable)==12);
        assert(intervalFor(YES,NO,YES,NO,&stable)==20);
        assert(intervalFor(YES,NO,YES,NO,&stable)==28);
        assert(intervalFor(YES,NO,YES,NO,&stable)==36);
        assert(intervalFor(YES,YES,YES,NO,&stable)==12);
        assert(intervalFor(NO,NO,YES,NO,&stable)==120);
        assert(intervalFor(NO,NO,NO,NO,&stable)==12);
        assert(!due(on,on,36,YES) && due(on,on,60,YES));
        assert(due(on,off,1,NO) && !due(off,off,60,NO) && due(off,off,120,NO));
        NSDictionary *published=@{@"confirmed":@1,@"attempted":@1,@"error":@0};
        NSDictionary *cleared=@{@"confirmed":@1,@"attempted":@0,@"error":@0};
        assert(!due(published,cleared,12,YES));
        assert(due(published,cleared,60,YES));
        assert(due(cleared,published,1,YES));
        assert(due(published,(@{@"confirmed":@1,@"attempted":@0,@"error":@1}),1,YES));
        assert(due(published,(@{@"confirmed":@0,@"attempted":@0,@"error":@0}),1,YES));
        puts("RH10 transient receipt merge, heartbeat, action and error checks passed");
        unsigned failures=0;
        assert(retryInterval(12,EPERM,YES,&failures)==12);
        assert(retryInterval(12,EPERM,NO,&failures)==24);
        assert(retryInterval(12,EPERM,NO,&failures)==48);
        assert(retryInterval(12,EPERM,NO,&failures)==60);
        assert(retryInterval(12,EPERM,NO,&failures)==60);
        assert(retryInterval(12,0,NO,&failures)==12 && !failures);
        puts("RH10 bounded retry checks passed");
        puts("RH10 checkpoint, restoration, external change, crash, legacy, reboot, bounded history and idle checks passed");
        unlink(journal.fileSystemRepresentation);
        puts("service simulation passed");
    }
}
