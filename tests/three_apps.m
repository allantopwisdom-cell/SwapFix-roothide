#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

#include <poll.h>
#include <notify.h>
static NSString *sampleFile,*selectionFile;
#define SFProbeEvent "com.swapfix.rh071.snapshot.v4"
#define SFProbeFile sampleFile
#define SFConfigPath selectionFile
static NSDictionary *readFixture(NSString *path,uid_t ignored) { return SFRead(path,getuid()); }
#define SFRead readFixture
#include "../Daemon/DiagnosticRequest.h"
#undef SFRead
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
        sampleFile=[journal stringByAppendingString:@".sample"];
        selectionFile=[journal stringByAppendingString:@".selection"];
        assert(SFSaveSelection(selectionFile,geteuid(),ids,NO,NULL));
        int fds[2],none=-1;
        uint32_t token=1;
        assert(pipe(fds)==0);
        assert(write(fds[1],&token,4)==4);
        waitCycle(&none,&fds[0],1);
        NSDictionary *first=SFRead(sampleFile,getuid());
        assert([first[@"items"] count]==3 && edits==2);
        assert(write(fds[1],&token,4)==4 && write(fds[1],&token,4)==4);
        waitCycle(&none,&fds[0],2);
        NSDictionary *second=SFRead(sampleFile,getuid());
        assert(second && ![second[@"generation"] isEqual:first[@"generation"]] && edits==2);
        close(fds[0]); close(fds[1]);
        unlink(sampleFile.fileSystemRepresentation);
        unlink(selectionFile.fileSystemRepresentation);
        puts("RH4 rapid diagnostic requests delivered via pipe without policy changes");
        unlink(journal.fileSystemRepresentation);
        puts("RH4 three-app comparison: two routes to band 0 correctly distinguished");
    }
}
