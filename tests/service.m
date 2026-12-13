#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

static SFEntry row;
static uint64_t identity;
static int writes;
static BOOL deny,readDeny;
static NSString *appID(int pid) { return pid==42 ? @"org.example.app" : nil; }
static int fakeInfo(int pid, int flavor, uint64_t arg, void *buf, int size) {
    assert(pid==42 && flavor==17 && size==56);
    memcpy((char *)buf+16,&identity,8);
    return size;
}
static int fakeMem(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    assert(!flags && (!pid || pid==42));
    if (cmd==1) {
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
        identity=99;
        row.state=0; assert([SFSnapshot(on) containsString:@"未挂起"]);
        row.state=3; assert([SFSnapshot(on) containsString:@"已冻结"]);
        row.state=65; assert([SFSnapshot(on) containsString:@"断言"]);
        row.state=9; assert([SFSnapshot(on) containsString:@"其他状态"]);
        row.state=1; row.band=30; assert([SFSnapshot(on) containsString:@"不在空闲档"]);
        row.band=0;
        assert(!writes && !attempted && !leases.count && !lastError && !confirmed);
        puts("RH3 read-only diagnostic cases passed, zero policy calls");
        protect(@[]); protect(@[@"org.example.other"]);
        assert(!writes && !leases.count);
        protect(selected);
        assert(writes==1 && row.band==40 && confirmed==1);
        assert(attempted==1 && [SFSnapshot(on) containsString:@"已有本服务记录"]);
        assert(writes==1 && confirmed==1 && leases.count==1 && attempted==1);
        leases=[SFRead(journal,getuid()) mutableCopy];
        assert(validJournal(leases) && leases.count==1);
        confirmed=0;
        reconcile(selected);
        assert(confirmed==1 && writes==1);
        reconcile(@[]);
        assert(!leases.count && writes==2 && row.band==0);
        deny=YES; protect(selected);
        assert(lastError==EPERM && writes==2);
        reconcile(@[]);
        deny=NO; protect(selected);
        identity++;
        reconcile(@[]);
        assert(!leases.count && writes==3);
        row.band=0; protect(selected); row.band=100;
        reconcile(@[]);
        assert(!leases.count && writes==4 && row.band==100);
        row.band=0; row.state=3; protect(selected);
        assert(writes==4);
        row.state=1; protect(selected); row.data++;
        reconcile(@[]);
        assert(!leases.count && writes==5);
        unlink(journal.fileSystemRepresentation);
        puts("service simulation passed");
    }
}
