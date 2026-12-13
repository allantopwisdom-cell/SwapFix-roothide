#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

static SFEntry rows[3]={{42,0,13,0,1},{43,30,14,0,0x40},{44,30,15,0,0x41}};
static NSArray *ids;
static int edits;
static NSString *appID(int pid) { return ids[pid-42]; }
static int info(int pid,int flavor,uint64_t arg,void *buf,int size) {
    uint64_t unique=pid+200;
    memcpy((char *)buf+16,&unique,8);
    return size;
}
static int mock(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    if (!pid) { assert(cmd==1 && size>=sizeof(rows)); memcpy(buf,rows,sizeof(rows)); return sizeof(rows); }
    assert(pid>=42 && pid<=44);
    if (cmd==1) { memcpy(buf,&rows[pid-42],sizeof(SFEntry)); return sizeof(SFEntry); }
    assert(cmd==2 && pid==42);
    rows[0].band=((SFProperties *)buf)->band;
    edits++;
    return 0;
}
int main(void) {
    @autoreleasepool {
        journal=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        ids=@[@"org.example.one",@"org.example.two",@"org.example.three"];
        bootID=NSUUID.UUID.UUIDString;
        leases=[NSMutableDictionary dictionary]; history=@[];
        memctl=mock; pidinfo=info;
        beginCycle(); reconcile(ids); protect(ids);
        assert(edits==1 && confirmed==1 && attempted==1 && rows[0].band==40);
        NSArray *items=snapshotPayload(SFPanelConfig(ids,YES))[@"items"];
        assert(items.count==3 && [items[0] containsString:@"已有本服务记录"]);
        assert([items[1] containsString:@"未挂起"] && [items[1] containsString:@"断言"]);
        assert([items[2] containsString:@"断言"] && ![items[2] containsString:@"未挂起"]);
        assert(edits==1 && ![items.description containsString:@"org.example"]);
        NSDictionary *checkpoint=SFRead(journal,getuid());
        assert(loadCheckpoint(checkpoint));
        beginCycle(); reconcile(@[]);
        assert(!leases.count && restored==1 && released==0 && edits==2 && !attempted);
        assert(loadCheckpoint(checkpoint));
        rows[0].state=0; rows[1].band=rows[2].band=40;
        beginCycle(); reconcile(@[]);
        assert(!leases.count && !restored && released==1 && edits==2 && !restoreAttempts);
        assert([history[0][@"code"] isEqual:@"external"]);
        unlink(journal.fileSystemRepresentation);
        puts("RH4 three-app comparison: two routes to band 0 correctly distinguished");
    }
}
