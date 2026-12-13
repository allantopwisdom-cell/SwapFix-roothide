#define SF_HOST_TEST 1
#import "../Common.h"
#include <assert.h>
int main(void) {
    @autoreleasepool {
        NSDictionary *d=@{@"enabled":@YES,@"protect_bids":@[@"org.example.one"]};
        assert([SFConfig(d) isEqual:d]);
        assert(!SFConfig(nil));
        assert(!SFConfig(@42));
        for (id ids in @[@[@1],@[@"com.apple.mobilephone"],@[@"x.x",@"x.x"],@[@"x.y",@"a.b",@"b.c",@"c.d"],@[@"a/b.c"],@"oops"])
            assert(!SFConfig((@{@"enabled":@YES,@"protect_bids":ids})));
        assert(!SFConfig((@{@"enabled":@1,@"protect_bids":@[]})));
        NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert(SFWrite(file,d,0600));
        assert([SFRead(file,getuid()) isEqual:d]);
        assert(!SFRead(file,getuid()+1));
        chmod(file.fileSystemRepresentation,0666);
        assert(!SFRead(file,getuid()));
        unlink(file.fileSystemRepresentation);
        assert(!SFRead(file,getuid()));
        puts("configuration tests passed");
    }
}
