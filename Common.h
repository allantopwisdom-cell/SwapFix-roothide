#pragma once
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include "Policy.h"
#ifndef SF_HOST_TEST
#include <roothide.h>
#define SFConfigPath jbroot(@"/var/mobile/Library/Preferences/com.swapfix.rh071.plist")
#define SFBackupPath jbroot(@"/var/mobile/Library/Preferences/com.swapfix.rh071.backup.plist")
#define SFStatusPath jbroot(@"/var/lib/swapfix071/status.plist")
#define SFJournalPath jbroot(@"/var/lib/swapfix071/leases.plist")
#endif

static inline BOOL SFTarget(void) {
    struct utsname u={0}; char build[64]={0}; size_t n=sizeof(build)-1;
    return !uname(&u) && !sysctlbyname("kern.osversion",build,&n,NULL,0) && SFDevice(u.machine,build);
}

static inline BOOL SFValidID(id bid) {
    if (![bid isKindOfClass:NSString.class] || [bid length] < 3 || [bid length] > 255 ||
        ![bid containsString:@"."] || [[bid lowercaseString] hasPrefix:@"com.apple."]) return NO;
    NSCharacterSet *ok=[NSCharacterSet characterSetWithCharactersInString:
        @"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.-"];
    return [bid rangeOfCharacterFromSet:ok.invertedSet].location == NSNotFound;
}

static inline NSDictionary *SFConfig(id raw) {
    if (![raw isKindOfClass:NSDictionary.class]) return nil;
    NSArray *ids=raw[@"protect_bids"];
    NSNumber *enabled=raw[@"enabled"];
    if (![ids isKindOfClass:NSArray.class] || ids.count>SFMaxApps ||
        ![enabled isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)enabled)!=CFBooleanGetTypeID()) return nil;
    for (id bid in ids) if (!SFValidID(bid)) return nil;
    if ([NSSet setWithArray:ids].count!=ids.count) return nil;
    return @{@"protect_bids":ids,@"enabled":enabled};
}

// Bound the input before parsing a file that can be changed by mobile.
static inline NSDictionary *SFRead(NSString *path, uid_t owner) {
    if (!path.length) return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    if (fd<0) return nil;
    struct stat s;
    if (fstat(fd,&s) || !S_ISREG(s.st_mode) || s.st_uid!=owner || s.st_size<1 ||
        s.st_size>16384 || s.st_nlink!=1 || (s.st_mode&0022)) { close(fd); return nil; }
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)s.st_size];
    ssize_t n=read(fd,data.mutableBytes,data.length);
    close(fd);
    if (n!=s.st_size) return nil;
    id obj=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}
static inline BOOL SFWrite(NSString *path, NSDictionary *value, mode_t mode) {
    if (!path.length || !value) return NO;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data.length || data.length>16384) return NO;
    NSString *tmp=[path stringByAppendingPathExtension:NSUUID.UUID.UUIDString];
    int fd=open(tmp.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_CLOEXEC|O_NOFOLLOW,0600);
    if (fd<0) return NO;
    BOOL ok=write(fd,data.bytes,data.length)==(ssize_t)data.length && !fchmod(fd,mode) && !fsync(fd);
    if (close(fd) || !ok || rename(tmp.fileSystemRepresentation,path.fileSystemRepresentation)) {
        unlink(tmp.fileSystemRepresentation);
        return NO;
    }
    return YES;
}
static inline NSString *SFSwapText(void) {
    struct { uint64_t total, avail, used; uint32_t page; int32_t encrypted; } u={0};
    size_t n=sizeof(u);
    if (sysctlbyname("vm.swapusage",&u,&n,NULL,0) || n<24 || u.used>u.total)
        return @"系统未提供有效的 Swap 数值";
    if (!u.total) return @"当前已分配 0 MiB";
    return [NSString stringWithFormat:@"已用 %.1f / 已分配 %.1f MiB（%.1f%%）",
        u.used/1048576.,u.total/1048576.,100.*u.used/u.total];
}
