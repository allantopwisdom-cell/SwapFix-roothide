// The private checkpoint combines durable ownership and anonymous recovery events.
// "prepared" is intent only. An interrupted or legacy request never authorizes a restore.
static NSString *bootID;
static NSArray *history;
static unsigned restoreAttempts, restored, released, uncertain;
static BOOL numeric(id x) {
    return [x isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)x)!=CFBooleanGetTypeID() &&
        !CFNumberIsFloatType((__bridge CFNumberRef)x);
}
static BOOL validJournal(NSDictionary *d) {
    if (![d isKindOfClass:NSDictionary.class] || d.count>SFMaxApps) return NO;
    NSMutableSet *seen=[NSMutableSet set];
    for (NSString *key in d) {
        NSDictionary *r=d[key];
        if (![key isKindOfClass:NSString.class] || key.intValue<=1 ||
            ![key isEqual:@(key.intValue).stringValue] || ![r isKindOfClass:NSDictionary.class] ||
            !SFValidID(r[@"bid"]) || [seen containsObject:r[@"bid"]] ||
            !numeric(r[@"id"]) || [r[@"id"] longLongValue]<=0 || !numeric(r[@"data"])) return NO;
        [seen addObject:r[@"bid"]];
        if (!r[@"phase"]) continue; // legacy record, inventory only
        if (![@[@"prepared",@"owned"] containsObject:r[@"phase"]] ||
            !numeric(r[@"slot"]) || [r[@"slot"] intValue]<1 || [r[@"slot"] intValue]>SFMaxApps ||
            ![r[@"boot"] isKindOfClass:NSString.class] ||
            ![[NSUUID alloc] initWithUUIDString:r[@"boot"]]) return NO;
    }
    return YES;
}
static NSString *eventText(NSString *code) {
    NSDictionary *names=@{@"restored":@"插件已恢复至空闲档并回读",
        @"external":@"旧版记录，档位或进程数据已变，未写回",
        @"band":@"档位已变，未写回",
        @"data":@"进程数据已变，未写回",
        @"both":@"档位和进程数据均已变，未写回",
        @"exited":@"原进程已退出，未写回",
        @"identity":@"进程身份已变，未写回",
        @"boot":@"上次开机的记录已失效",
        @"unknown":@"旧版或中断记录，归属未确认，未写回",
        @"rejected":@"调整未完成，未确认保护",
        @"unverified":@"调整后无法核实，未认领档位"};
    return [code isKindOfClass:NSString.class] ? names[code] : nil;
}
static BOOL loadCheckpoint(NSDictionary *root) {
    if (![root isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *d=root;
    NSArray *events=@[];
    if (root[@"format"]) {
        if (![root[@"format"] isEqual:@4] && ![root[@"format"] isEqual:@5]) return NO;
        d=root[@"records"];
        events=root[@"events"];
        if (![events isKindOfClass:NSArray.class] || events.count>6) return NO;
        for (NSDictionary *r in events) {
            if (![r isKindOfClass:NSDictionary.class] || r.count!=3 || !eventText(r[@"code"]) ||
                !numeric(r[@"ts"]) || !numeric(r[@"slot"]) || [r[@"slot"] intValue]<0 ||
                [r[@"slot"] intValue]>SFMaxApps) return NO;
        }
    }
    if (!validJournal(d)) return NO;
    for (NSDictionary *r in d.allValues)
        if (!root[@"format"] && r[@"phase"]) return NO;
    leases=[d mutableCopy];
    history=[events copy];
    liveTraces=nil;
    return YES;
}
static BOOL commitState(NSDictionary *d, NSArray *events) {
    NSDictionary *package=@{@"format":@5,@"records":d,@"events":events ?: @[]};
    if (!SFWrite(SFJournalPath,package,0600)) { lastError=EIO; return NO; }
    leases=[d mutableCopy];
    history=[events copy] ?: @[];
    return YES;
}
static BOOL persist(NSDictionary *d) { return commitState(d,history); }
static void finishRecord(NSString *key, NSString *code) {
    NSMutableDictionary *d=[leases mutableCopy];
    NSDictionary *r=d[key];
    NSNumber *slot=r[@"slot"] ?: @0;
    [d removeObjectForKey:key];
    NSMutableArray *events=[NSMutableArray arrayWithArray:history ?: @[]];
    [events insertObject:@{@"code":code,@"slot":slot,@"ts":@((long long)time(NULL))} atIndex:0];
    if (events.count>6) [events removeLastObject];
    if (commitState(d,events)) {
        finishTrace(key,r[@"bid"],eventText(code));
        countAction(r[@"bid"],code);
        if ([code isEqual:@"restored"]) restored++;
        else if ([code isEqual:@"unknown"] || [code isEqual:@"unverified"]) uncertain++;
        else if (![code isEqual:@"rejected"]) released++;
    }
}
static NSArray *eventLines(void) {
    NSMutableArray *out=[NSMutableArray array];
    for (NSDictionary *r in history) {
        NSString *slot=[r[@"slot"] intValue] ? [NSString stringWithFormat:@"当时 #%@ · ",r[@"slot"]] : @"";
        [out addObject:@{@"ts":r[@"ts"],@"label":[slot stringByAppendingString:eventText(r[@"code"])]}];
    }
    return out;
}
static BOOL owns(NSDictionary *r) {
    return bootID && [r[@"phase"] isEqual:@"owned"] && [r[@"boot"] isEqual:bootID];
}
