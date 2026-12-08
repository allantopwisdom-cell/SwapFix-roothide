//
//  SwapFixPrefs.m
//  SwapFix roothide port — 设置面板
//
//  与原作者面板结构一致：主面板（Root.plist）+ 容量选择 + 保护 App 选择。
//  PSListController / PSSpecifier 等符号由 Preferences 进程在运行时提供
//  （编译时 -undefined,dynamic_lookup，与原版做法相同）。
//

#import <UIKit/UIKit.h>
#include <roothide.h>
#include <sys/sysctl.h>
#include <math.h>

@interface PSListController : UIViewController {
@protected
    NSArray *_specifiers;   // Preferences 进程运行时实例变量；此处声明使子类可直接使用
}
- (id)specifiers;
- (id)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)specifierForID:(NSString *)id;
- (void)reloadSpecifier:(id)specifier animated:(BOOL)animated;
- (void)reloadSpecifiers;
@property(nonatomic,retain) UITableView *tableView;
@end

@interface PSSpecifier : NSObject
+ (id)preferenceSpecifierNamed:(NSString *)name
                        target:(id)target
                           set:(SEL)set
                           get:(SEL)get
                        detail:(Class)detail
                          cell:(int)cell
                          edit:(Class)edit;
+ (id)emptyGroupSpecifier;
@property (nonatomic, retain) NSDictionary *properties;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, retain) NSString *name;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

// —— 私有 API：已安装应用列表（jailbreak 环境可用）——
@interface LSApplicationProxy : NSObject
- (NSString *)applicationIdentifier;
- (NSString *)localizedName;
- (BOOL)isSystemApplication;
@end
@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end

#define PSSwitchCellType 6
#define PSGroupCellCell 0

static NSString *SFPrefsPath(void) { return jbroot(@"/var/mobile/Library/Preferences/com.gavin.swapfix.plist"); }
static BOOL SFSavePrefs(NSDictionary *d, UIViewController *owner) {
    NSString *path = SFPrefsPath();
    if (path.length && [d writeToFile:path atomically:YES]) return YES;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法保存设置" message:@"请检查配置路径与权限。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    if (!owner.presentedViewController) [owner presentViewController:alert animated:YES completion:nil];
    return NO;
}

static NSDictionary *SFPrefs(void)
{
    return [NSDictionary dictionaryWithContentsOfFile:SFPrefsPath()] ?: @{};
}

static double SFCapacity(void)
{
    double gb = [SFPrefs()[@"swap_gb"] doubleValue];
    return gb > 0 ? gb : 2.0;
}

#pragma mark - 主面板

@interface SwapFixController : PSListController
- (NSString *)capacityValue:(PSSpecifier *)specifier;
- (NSString *)statusFooter:(PSSpecifier *)specifier;
@property(nonatomic,strong) NSTimer *refreshTimer;
@property(nonatomic,strong) UILabel *swapHeader;
@end

@implementation SwapFixController
- (id)readPortSwitch:(PSSpecifier *)specifier
{
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return @NO;
    id v = SFPrefs()[key];
    return v ?: [specifier propertyForKey:@"default"] ?: @NO;
}
- (void)writePortSwitch:(id)value specifier:(PSSpecifier *)specifier
{
    NSString *key = [specifier propertyForKey:@"key"];
    if (![key isEqualToString:@"enable_apply_20f66_v114"] && ![key isEqualToString:@"swap_all_apps"]) return;
    NSMutableDictionary *d = [SFPrefs() mutableCopy];
    d[key] = @([value boolValue]);
    if (!SFSavePrefs(d, self)) {
        [self reloadSpecifiers];
    }
}
- (id)specifiers
{
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}
- (NSString *)capacityValue:(PSSpecifier *)specifier
{
    (void)specifier;
    double gb = SFCapacity();
    if (fabs(gb - 0.625) < 0.001) return @"640 MB";
    if (gb == (int)gb) return [NSString stringWithFormat:@"%d GB", (int)gb];
    return [NSString stringWithFormat:@"%.1f GB", gb];
}
- (NSString *)statusFooter:(PSSpecifier *)specifier
{
    (void)specifier;
    // 与 daemon 写状态文件同路径（rootHide 下 /var/mobile 已重定向到 jbroot）
    NSString *path = jbroot(@"/var/mobile/Library/Preferences/swapfix.status.json");
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d.length) return @"尚未运行过探测。请在新终端执行 /var/jb/usr/local/bin/swapfixd --probe。";
    NSDictionary *s = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![s isKindOfClass:[NSDictionary class]]) return @"状态文件无法解析，请查看 swapfixd.log。";
    NSString *mode = [s[@"mode"] isKindOfClass:[NSString class]] ? s[@"mode"] : @"?";
    NSArray *applied = [s[@"applied"] isKindOfClass:[NSArray class]] ? s[@"applied"] : @[];
    NSArray *skipped = [s[@"skipped"] isKindOfClass:[NSArray class]] ? s[@"skipped"] : @[];
    NSArray *errors = [s[@"errors"] isKindOfClass:[NSArray class]] ? s[@"errors"] : @[];
    NSString *device = [s[@"device"] isKindOfClass:[NSString class]] ? s[@"device"] : @"?";
    NSString *os = [s[@"osversion"] isKindOfClass:[NSString class]] ? s[@"osversion"] : @"?";
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"设备 %@ / %@｜最近模式：%@｜成功 %lu｜跳过 %lu｜错误 %lu",
        device, os, mode, (unsigned long)applied.count, (unsigned long)skipped.count, (unsigned long)errors.count];
    if (errors.count) {
        [out appendString:@"\n最近错误："];
        NSArray *recent = errors.count > 3 ? [errors subarrayWithRange:NSMakeRange(0, 3)] : errors;
        for (NSString *e in recent) {
            if ([e isKindOfClass:[NSString class]]) [out appendFormat:@"\n· %@", e];
        }
    }
    return out;
}
- (void)refreshSwapHeader {
    struct { uint64_t total, avail, used; uint32_t pagesize; int32_t encrypted; } u = {0};
    size_t len = sizeof(u);
    BOOL ok = sysctlbyname("vm.swapusage", &u, &len, NULL, 0) == 0 && len == sizeof(u);
    self.swapHeader.text = ok ? [NSString stringWithFormat:@"Swap 用量 %.1f / %.1f MB\n可用 %.1f MB", u.used/1048576.0, u.total/1048576.0, u.avail/1048576.0] : @"Swap 用量暂不可读取";
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];
    UITableView *table = self.tableView;
    if (table) {
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(table.bounds), 70)];
        label.numberOfLines = 2;
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = UIColor.secondaryLabelColor;
        self.swapHeader = label;
        table.tableHeaderView = label;
    }
    [self refreshSwapHeader];
    [self.refreshTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *timer) { [weakSelf refreshSwapHeader]; }];
}
- (void)viewWillDisappear:(BOOL)animated {
    [self.refreshTimer invalidate]; self.refreshTimer = nil;
    [super viewWillDisappear:animated];
}
@end

#pragma mark - 容量选择

@interface SwapFixCapacityPicker : PSListController
- (NSNumber *)checkedForCapacity:(PSSpecifier *)specifier;
- (void)setCapacity:(id)value specifier:(PSSpecifier *)specifier;
@end

@implementation SwapFixCapacityPicker
- (id)specifiers
{
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];
        [specs addObject:[PSSpecifier emptyGroupSpecifier]];

        NSArray *values = @[@0.625, @1.0, @2.0, @3.0, @4.0];
        for (NSNumber *v in values) {
            PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:
                              (fabs(v.doubleValue - 0.625) < 0.001 ? @"640 MB" : [NSString stringWithFormat:@"%@ GB", v])
                              target:self set:@selector(setCapacity:specifier:) get:@selector(checkedForCapacity:)
                              detail:Nil cell:PSSwitchCellType edit:Nil];
            [s setProperty:v forKey:@"sf_capacity"];
            [s setProperty:[NSString stringWithFormat:@"cap_%@", v] forKey:@"identifier"];
            [specs addObject:s];
        }

        PSSpecifier *group = [PSSpecifier emptyGroupSpecifier];
        [group setProperty:@"容量越大后台越能扛。缩容需要重启手机才生效。" forKey:@"footerText"];
        [specs addObject:group];

        _specifiers = specs;
    }
    return _specifiers;
}
- (NSNumber *)checkedForCapacity:(PSSpecifier *)specifier
{
    double cap = [[specifier propertyForKey:@"sf_capacity"] doubleValue];
    return @(fabs(SFCapacity() - cap) < 0.01);
}
- (void)setCapacity:(id)value specifier:(PSSpecifier *)specifier
{
    if (![value boolValue]) { [self reloadSpecifiers]; return; }
    double cap = [[specifier propertyForKey:@"sf_capacity"] doubleValue];
    NSMutableDictionary *d = [SFPrefs() mutableCopy];
    d[@"swap_gb"] = @(cap);
    SFSavePrefs(d, self);
    [self reloadSpecifiers];
}
@end

#pragma mark - 保护 App 选择

@interface SwapFixAppPicker : PSListController <UISearchResultsUpdating>
@property(nonatomic,copy) NSString *query;
@property(nonatomic,strong) UISearchController *appSearch;
@property(nonatomic,copy) NSArray *installedApps;
- (NSNumber *)checkedForApp:(PSSpecifier *)specifier;
- (void)setAppValue:(id)value specifier:(PSSpecifier *)specifier;
@end

@implementation SwapFixAppPicker

static NSArray *SFInstalledApps(void)
{
    NSMutableArray *out = [NSMutableArray array];
    @try {
        id ws = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
        NSArray *apps = [ws allInstalledApplications];
        for (id proxy in apps) {
            NSString *bid = [proxy applicationIdentifier];
            NSString *name = [proxy localizedName];
            BOOL system = [proxy isSystemApplication];
            if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                [out addObject:@{@"bid": bid,
                                 @"name": [name isKindOfClass:[NSString class]] && name.length ? name : bid,
                                 @"system": @(system)}];
            }
        }
    } @catch (NSException *e) { (void)e; }
    if (out.count == 0) {
        // 兜底：扫应用目录
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *roots = @[@"/Applications", @"/var/containers/Bundle/Application"];
        for (NSString *root in roots) {
            NSArray *subs = [fm contentsOfDirectoryAtPath:root error:nil] ?: @[];
            for (NSString *sub in subs) {
                NSString *dir = [root stringByAppendingPathComponent:sub];
                BOOL isDir = NO;
                if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
                NSArray *apps = [fm contentsOfDirectoryAtPath:dir error:nil] ?: @[];
                for (NSString *a in apps) {
                    if (![a hasSuffix:@".app"]) continue;
                    NSString *appDir = [dir stringByAppendingPathComponent:a];
                    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                                          [appDir stringByAppendingPathComponent:@"Info.plist"]];
                    NSString *bid = info[@"CFBundleIdentifier"];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                        NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: bid;
                        [out addObject:@{@"bid": bid, @"name": name,
                                         @"system": @([root hasPrefix:@"/Applications"])}];
                    }
                }
            }
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] compare:b[@"name"] options:NSCaseInsensitiveSearch];
    }];
    return out;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.appSearch = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.appSearch.searchResultsUpdater = self;
    self.appSearch.obscuresBackgroundDuringPresentation = NO;
    self.appSearch.searchBar.placeholder = @"搜索 App";
    self.navigationItem.searchController = self.appSearch;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.query = searchController.searchBar.text ?: @"";
    _specifiers = nil;
    [self reloadSpecifiers];
}
- (id)specifiers
{
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];
        PSSpecifier *group = [PSSpecifier emptyGroupSpecifier];
        [group setProperty:@"勾选后，App 在后台的 Jetsam 档位会抬到 95；内存紧张时系统优先清理未勾选的 App。"
                    forKey:@"footerText"];
        [specs addObject:group];

        if (!self.installedApps) self.installedApps = SFInstalledApps();
        for (NSDictionary *app in self.installedApps) {
            if (self.query.length && ![app[@"name"] localizedCaseInsensitiveContainsString:self.query] && ![app[@"bid"] localizedCaseInsensitiveContainsString:self.query]) continue;
            PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:app[@"name"]
                              target:self set:@selector(setAppValue:specifier:) get:@selector(checkedForApp:)
                              detail:Nil cell:PSSwitchCellType edit:Nil];
            [s setProperty:app[@"bid"] forKey:@"sf_bid"];
            [s setProperty:[@"app_" stringByAppendingString:app[@"bid"]] forKey:@"identifier"];
            [specs addObject:s];
        }
        _specifiers = specs;
    }
    return _specifiers;
}

- (NSArray *)protectedBids
{
    id arr = SFPrefs()[@"protect_bids"];
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}

- (NSNumber *)checkedForApp:(PSSpecifier *)specifier
{
    NSString *bid = [specifier propertyForKey:@"sf_bid"];
    return @([[self protectedBids] containsObject:bid]);
}

- (void)setAppValue:(id)value specifier:(PSSpecifier *)specifier
{
    NSString *bid = [specifier propertyForKey:@"sf_bid"];
    NSMutableArray *bids = [[self protectedBids] mutableCopy];
    if (!bid.length) return;
    if (![value boolValue]) [bids removeObject:bid];
    else if (![bids containsObject:bid]) [bids addObject:bid];
    NSMutableDictionary *d = [SFPrefs() mutableCopy];
    d[@"protect_bids"] = bids;
    SFSavePrefs(d, self);
    [self reloadSpecifier:specifier animated:YES];
}
@end
