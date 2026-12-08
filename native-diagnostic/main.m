// Independent, read-only native compatibility probe. No kernel primitives.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <math.h>
#include <string.h>
#include <stdio.h>

static NSString * const Version = @"1.2.0~diag1.2";
static const NSUInteger Limit = 1024 * 1024;
static BOOL IsBool(id value) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}
static NSDictionary *Normalize(id root) {
    if (![root isKindOfClass:NSDictionary.class]) return @{@"valid":@NO,@"error":@"not_dictionary"};
    NSDictionary *p = root;
    id raw = p[@"swap_gb"] ?: @"2";
    double cap = 0;
    if ([raw isKindOfClass:NSString.class]) {
        NSScanner *scanner = [NSScanner scannerWithString:raw];
        scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        scanner.charactersToBeSkipped = nil;
        if (![scanner scanDouble:&cap] || !scanner.isAtEnd)
            return @{@"valid":@NO,@"error":@"invalid_capacity"};
    } else if ([raw isKindOfClass:NSNumber.class] && !IsBool(raw)) {
        cap = [raw doubleValue];
    } else return @{@"valid":@NO,@"error":@"invalid_capacity"};
    if (!isfinite(cap) || !(cap == 0.625 || cap == 1 || cap == 2 || cap == 3 || cap == 4))
        return @{@"valid":@NO,@"error":@"unsupported_capacity"};
    for (NSString *k in @[@"swap_all_apps",@"enable_apply",@"patch_vm_config"]) {
        if (p[k] && !IsBool(p[k])) return @{@"valid":@NO,@"error":@"invalid_boolean",@"key":k};
    }
    id bids = p[@"protect_bids"] ?: @[];
    if (![bids isKindOfClass:NSArray.class]) return @{@"valid":@NO,@"error":@"invalid_protection_list"};
    NSMutableSet *unique = [NSMutableSet set];
    for (id bid in bids) {
        if (![bid isKindOfClass:NSString.class] || ![bid length])
            return @{@"valid":@NO,@"error":@"invalid_protection_list"};
        [unique addObject:bid];
    }
    return @{@"valid":@YES,@"capacityGiB":@(cap),@"capacityStoredType":[raw isKindOfClass:NSString.class]?@"string":@"number",
        @"capacityPresent":@(p[@"swap_gb"] != nil),@"swapAllAppsRequested":p[@"swap_all_apps"] ?: @YES,
        @"protectedAppCount":@(unique.count),@"duplicateAppCount":@([bids count]-unique.count),
        @"legacyEnableRequested":p[@"enable_apply"] ?: @NO,@"legacyRipeAgePresent":@(p[@"swap_ripe_age"] != nil),
        @"policyApplied":@NO};
}
static NSDictionary *Parse(NSData *data) {
    if (!data || data.length == 0 || data.length > Limit)
        return @{@"valid":@NO,@"error":@"invalid_size"};
    NSError *error = nil;
    id p = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error];
    if (!p || error) return @{@"valid":@NO,@"error":@"invalid_plist"};
    return Normalize(p);
}
static NSDictionary *ReadFile(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if (fd < 0) {
        int e=errno;
        return @{@"path":path,@"available":@NO,@"errno":@(e),
                 @"errorMessage":[NSString stringWithUTF8String:strerror(e)] ?: @"unknown"};
    }
    struct stat a,b;
    if (fstat(fd,&a)!=0 || !S_ISREG(a.st_mode) || a.st_size<=0 || a.st_size>(off_t)Limit) {
        close(fd); return @{@"path":path,@"available":@NO,@"error":@"not_regular_or_invalid_size"};
    }
    NSMutableData *data = [NSMutableData dataWithCapacity:(NSUInteger)a.st_size];
    unsigned char buf[4096];
    BOOL ok = YES;
    for (;;) {
        ssize_t n = read(fd,buf,sizeof buf);
        if (n<0 && errno==EINTR) continue;
        if (n<0 || (n>0 && data.length+(NSUInteger)n>Limit)) {ok=NO;break;}
        if (n==0) break;
        [data appendBytes:buf length:(NSUInteger)n];
    }
    if (fstat(fd,&b)!=0 || a.st_dev!=b.st_dev || a.st_ino!=b.st_ino ||
        a.st_size!=b.st_size || a.st_mtimespec.tv_sec!=b.st_mtimespec.tv_sec ||
        a.st_mtimespec.tv_nsec!=b.st_mtimespec.tv_nsec || data.length!=(NSUInteger)a.st_size) ok=NO;
    close(fd);
    if (!ok) return @{@"path":path,@"available":@NO,@"error":@"read_failed_or_changed"};
    return @{@"path":path,@"available":@YES,@"identity":[NSString stringWithFormat:@"%llu:%llu",(unsigned long long)a.st_dev,(unsigned long long)a.st_ino],
        @"preferences":Parse(data)};
}
static NSString *ReadString(const char *key) {
    char buf[256]={0}; size_t n=sizeof(buf)-1;
    if (sysctlbyname(key,buf,&n,NULL,0)!=0 || n==0 || n>=sizeof(buf)) return @"unavailable";
    buf[n]=0; return [NSString stringWithUTF8String:buf] ?: @"unavailable";
}
static NSString *SwapAccessState(int rc, int error, size_t returned, size_t expected) {
    if (rc != 0) return (error == EPERM || error == EACCES) ? @"access_denied" : @"read_failed";
    return returned == expected ? @"available" : @"unexpected_structure_size";
}
static NSDictionary *ReadSwap(void) {
    struct {uint64_t total,avail,used;uint32_t pagesize;int32_t encrypted;} u={0};
    size_t reported=0;
    errno=0;
    int sizeRC=sysctlbyname("vm.swapusage",NULL,&reported,NULL,0);
    int sizeError=sizeRC ? errno : 0;
    size_t n=sizeof u;
    errno=0;
    int rc=sysctlbyname("vm.swapusage",&u,&n,NULL,0);
    int e=rc ? errno : 0;
    NSMutableDictionary *result=[@{@"available":@NO,@"sizeQueryRC":@(sizeRC),
      @"sizeQueryErrno":@(sizeError),@"reportedSize":@(reported),
      @"readRC":@(rc),@"readErrno":@(e),@"expectedSize":@(sizeof u),
      @"returnedSize":@(n),@"accessState":SwapAccessState(rc,e,n,sizeof u),
      @"source":@"direct_sysctlbyname"} mutableCopy];
    if (rc!=0) {
        result[@"error"]=@"sysctl_read_failed";
        result[@"errorMessage"]=[NSString stringWithUTF8String:strerror(e)] ?: @"unknown";
        return result;
    }
    if (n!=sizeof u) { result[@"error"]=@"unexpected_structure_size"; return result; }
    [result addEntriesFromDictionary:@{@"available":@YES,@"totalBytes":@(u.total),
      @"usedBytes":@(u.used),@"availableBytes":@(u.avail),@"pageSize":@(u.pagesize),
      @"encrypted":@(u.encrypted!=0)}];
    return result;
}
static NSArray *CandidatePaths(NSArray *homes) {
    NSMutableOrderedSet *paths=[NSMutableOrderedSet orderedSetWithArray:@[
      @"/var/mobile/Library/Preferences/com.gavin.swapfix.plist",
      @"/var/jb/var/mobile/Library/Preferences/com.gavin.swapfix.plist"]];
    // Only inspect the normal home/current directory supplied by this process.
    // Do not search other containers, resolve private roots, or change permissions.
    for (id home in homes) {
        if (![home isKindOfClass:NSString.class] || ![home isAbsolutePath]) continue;
        NSString *p=[home stringByStandardizingPath];
        if (![p.lastPathComponent isEqualToString:@"mobile"]) continue;
        [paths addObject:[p stringByAppendingPathComponent:@"Library/Preferences/com.gavin.swapfix.plist"]];
    }
    return paths.array;
}
static NSDictionary *SelectCandidates(NSArray *files) {
    NSMutableDictionary *unique=[NSMutableDictionary dictionary];
    for (NSDictionary *file in files) {
        if (![file[@"available"] boolValue]) continue;
        NSString *identity=file[@"identity"];
        if (identity.length && !unique[identity]) unique[identity]=file;
    }
    NSString *state=unique.count>1?@"multiple_distinct_files":
        (unique.count==1?@"candidate_found":@"no_readable_file");
    return @{@"preferencePathState":state,
      @"selectedPreference":unique.count==1?unique.allValues.firstObject:@{},
      @"uniqueReadableFiles":@(unique.count)};
}
static BOOL ConfigurationReadable(NSDictionary *report) {
    NSDictionary *p=report[@"selectedPreference"][@"preferences"];
    return [report[@"targetMatch"] boolValue] &&
        [report[@"preferencePathState"] isEqual:@"candidate_found"] &&
        [p[@"valid"] boolValue] && [p[@"capacityPresent"] boolValue];
}
static int DiagnosticExit(NSDictionary *report) {
    if (![report[@"targetMatch"] boolValue]) return 3;
    if (!ConfigurationReadable(report)) return 4;
    if (![report[@"swap"][@"available"] boolValue]) return 5;
    return 0;
}
static NSDictionary *Readiness(NSDictionary *report) {
    BOOL config=ConfigurationReadable(report);
    BOOL swap=[report[@"swap"][@"available"] boolValue];
    return @{@"configurationReadPassed":@(config),
        @"directSwapReadPassed":@(swap),
        @"configurationOnlyExitCode":@([report[@"targetMatch"] boolValue] ? (config ? 0 : 4) : 3),
        @"uiMatchConfirmed":@NO,@"policyVerified":@NO,
        @"externalSwapStatisticsIncluded":@NO};
}
static NSDictionary *Probe(void) {
    NSString *device=ReadString("hw.machine"),*build=ReadString("kern.osversion");
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSArray *homes=@[env[@"HOME"] ?: @"",NSHomeDirectory() ?: @"",
       NSFileManager.defaultManager.currentDirectoryPath ?: @""];
    NSMutableArray *files=[NSMutableArray array];
    for (NSString *path in CandidatePaths(homes)) [files addObject:ReadFile(path)];
    NSMutableDictionary *report=[@{@"version":Version,@"mode":@"diagnostic_only",
       @"device":device,@"build":build,
       @"targetMatch":@([device isEqual:@"iPhone15,3"]&&[build isEqual:@"20F66"]),
       @"time":@([[NSDate date] timeIntervalSince1970]),@"candidates":files,
       @"swap":ReadSwap(),@"kernelPrimitiveUsed":@NO,@"kernelWritePerformed":@NO,
       @"policyApplied":@NO} mutableCopy];
    [report addEntriesFromDictionary:SelectCandidates(files)];
    report[@"diagnosticExitCode"]=@(DiagnosticExit(report));
    report[@"readiness"]=Readiness(report);
    return report;
}
static int SelfTest(void) {
    NSUInteger count=0;
    NSArray *valid=@[@"0.625",@"1",@"2.00",@"3",@"4",@2,@0.625];
    for (id cap in valid) {
        NSDictionary *p=Normalize(@{@"swap_gb":cap,@"swap_all_apps":@YES,@"protect_bids":@[@"example.app",@"example.app"]});
        if (![p[@"valid"] boolValue] || ![p[@"protectedAppCount"] isEqual:@1] || [p[@"policyApplied"] boolValue]) return 1;
        count++;
    }
    NSArray *invalid=@[@{@"swap_gb":@"2garbage"},@{@"swap_gb":@"NaN"},@{@"swap_gb":@YES},@{@"swap_gb":@1.5},
      @{@"enable_apply":@"false"},@{@"enable_apply":@1},@{@"protect_bids":@[@1]},@[]];
    for (id p in invalid) { if ([Normalize(p)[@"valid"] boolValue]) return 1; count++; }
    NSData *broken=[@"<plist><dict><key>enable_apply</key><false/><key>swap_all_apps</key><true/>" dataUsingEncoding:NSUTF8StringEncoding];
    if ([Parse(broken)[@"valid"] boolValue]) return 1;
    count++;
    for (NSNumber *format in @[@(NSPropertyListXMLFormat_v1_0),@(NSPropertyListBinaryFormat_v1_0)]) {
        NSData *d=[NSPropertyListSerialization dataWithPropertyList:@{@"swap_gb":@"2",@"enable_apply":@YES} format:format.unsignedIntegerValue options:0 error:NULL];
        NSDictionary *p=Parse(d);
        if (![p[@"valid"] boolValue]||![p[@"legacyEnableRequested"] boolValue]||[p[@"policyApplied"] boolValue]) return 1;
        count++;
    }
    NSArray *paths=CandidatePaths(@[@"/var/mobile",@"/example/mobile",@"/example/mobile/",@"/var/root",@"/example/other",@"relative/mobile"]);
    if (paths.count!=3 || ![paths containsObject:@"/example/mobile/Library/Preferences/com.gavin.swapfix.plist"]) return 1;
    count++;
    NSDictionary *a=@{@"available":@YES,@"identity":@"1:2",@"preferences":Normalize(@{@"swap_gb":@"2"})};
    NSDictionary *alias=@{@"available":@YES,@"identity":@"1:2"};
    NSDictionary *other=@{@"available":@YES,@"identity":@"1:3"};
    if (![SelectCandidates(@[a,alias])[@"preferencePathState"] isEqual:@"candidate_found"]) return 1; count++;
    if (![SelectCandidates(@[a,other])[@"preferencePathState"] isEqual:@"multiple_distinct_files"]) return 1; count++;
    if (![SelectCandidates(@[@{@"available":@NO}])[@"preferencePathState"] isEqual:@"no_readable_file"]) return 1; count++;
    NSMutableDictionary *report=[SelectCandidates(@[a]) mutableCopy];
    report[@"targetMatch"]=@YES; report[@"swap"]=@{@"available":@YES};
    if (DiagnosticExit(report)!=0) return 1; count++;
    report[@"swap"]=@{@"available":@NO};
    if (DiagnosticExit(report)!=5) return 1; count++;
    report[@"selectedPreference"]=@{@"preferences":Normalize(@{})};
    if (DiagnosticExit(report)!=4) return 1; count++;
    report[@"targetMatch"]=@NO;
    if (DiagnosticExit(report)!=3) return 1; count++;
    if (![SwapAccessState(-1,EPERM,32,32) isEqual:@"access_denied"]) return 1; count++;
    if (![SwapAccessState(-1,EACCES,32,32) isEqual:@"access_denied"]) return 1; count++;
    if (![SwapAccessState(-1,EINVAL,32,32) isEqual:@"read_failed"]) return 1; count++;
    if (![SwapAccessState(0,0,24,32) isEqual:@"unexpected_structure_size"]) return 1; count++;
    if (![SwapAccessState(0,0,32,32) isEqual:@"available"]) return 1; count++;
    report=[SelectCandidates(@[a]) mutableCopy];
    report[@"targetMatch"]=@YES; report[@"swap"]=@{@"available":@NO};
    NSDictionary *ready=Readiness(report);
    if (![ready[@"configurationReadPassed"] boolValue] || [ready[@"directSwapReadPassed"] boolValue] ||
        [ready[@"configurationOnlyExitCode"] intValue]!=0 || DiagnosticExit(report)!=5) return 1; count++;
    if ([ready[@"uiMatchConfirmed"] boolValue] || [ready[@"policyVerified"] boolValue] ||
        [ready[@"externalSwapStatisticsIncluded"] boolValue]) return 1; count++;
    printf("PASS %lu isolated checks\n",(unsigned long)count); return 0;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc==2 && strcmp(argv[1],"--self-test")==0) return SelfTest();
        BOOL configOnly=argc==2 && strcmp(argv[1],"--check-config")==0;
        if (argc!=2 || (!configOnly && strcmp(argv[1],"--probe")!=0)) {
            fprintf(stderr,"usage: swapfix-native-probe --probe | --check-config | --self-test\n"); return 2;
        }
        NSDictionary *report=Probe();
        NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
        if (!data) return 1;
        if (fwrite(data.bytes,1,data.length,stdout)!=data.length || fputc('\n',stdout)==EOF || fflush(stdout)!=0) return 1;
        return configOnly ? [Readiness(report)[@"configurationOnlyExitCode"] intValue] : DiagnosticExit(report);
    }
}