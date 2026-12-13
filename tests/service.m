#define SF_HOST_TEST 1
#import <Foundation/Foundation.h>
static NSString *journal;
#define SFJournalPath journal
#import "../Daemon/swapfixd.m"
#include <assert.h>

static SFEntry row;
static uint64_t identity;
static int writes;
static BOOL deny;
static NSString *appID(int pid) { return pid==42 ? @"org.example.app" : nil; }
static int fakeInfo(int pid, int flavor, uint64_t arg, void *buf, int size) {
    assert(pid==42 && flavor==17 && size==56);
    memcpy((char *)buf+16,&identity,8);
    return size;
}
static int fakeMem(uint32_t cmd,int pid,uint32_t flags,void *buf,size_t size) {
    assert(!flags && (!pid || pid==42));
    if (cmd==1) {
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
        protect(@[]); protect(@[@"org.example.other"]);
        assert(!writes && !leases.count);
        protect(selected);
        assert(writes==1 && row.band==40 && confirmed==1);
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
