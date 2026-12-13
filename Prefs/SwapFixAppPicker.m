// Adapted from SwapFixAppPicker.m by gavin.
#import "Panel.h"
#import <dlfcn.h>
@protocol SFWorkspace
+ (id)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end
@protocol SFProxy
- (NSString *)bundleIdentifier;
- (NSString *)localizedName;
- (NSURL *)bundleURL;
@end

@interface SwapFixAppPicker ()
@property(nonatomic,copy) NSDictionary *baseline;
@property(nonatomic,copy) NSArray *candidates;
@property(nonatomic,copy) NSArray *apps;
@property(nonatomic,copy) NSArray *visibleApps;
@property(nonatomic,strong) NSMutableArray *selected;
@property(nonatomic,strong) UISearchBar *search;
@end

@implementation SwapFixAppPicker
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"选择后台 App";
    self.selected=[SFSettings()[@"protect_bids"] mutableCopy];
    if (self.legacyPreview) {
        self.title=@"预览原版名单";
        self.baseline=SFRead(SFConfigPath,501);
        self.selected=[NSMutableArray array];
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"导入" style:UIBarButtonItemStyleDone target:self action:@selector(importSelection)];
        self.navigationItem.rightBarButtonItem.enabled=NO;
    }
    self.search=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,56)];
    self.search.delegate=self;
    self.search.placeholder=@"搜索名称或 Bundle ID";
    self.tableView.tableHeaderView=self.search;
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            NSMutableDictionary *names=[NSMutableDictionary dictionary];
            @try {
                dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
                Class<SFWorkspace> cls=(Class<SFWorkspace>)NSClassFromString(@"LSApplicationWorkspace");
                id<SFWorkspace> ws=[(Class)cls respondsToSelector:@selector(defaultWorkspace)] ? [cls defaultWorkspace] : nil;
                NSArray *apps=[(id)ws respondsToSelector:@selector(allInstalledApplications)] ? [ws allInstalledApplications] : nil;
                if ([apps isKindOfClass:NSArray.class]) for (id<SFProxy> app in apps) {
                    if (![(id)app respondsToSelector:@selector(bundleIdentifier)] ||
                        ![(id)app respondsToSelector:@selector(bundleURL)]) continue;
                    NSString *bid=[app bundleIdentifier];
                    NSString *path=[app bundleURL].path;
                    if (!SFValidID(bid) || ![path containsString:@"/var/containers/Bundle/Application/"] || ![path hasSuffix:@".app"]) continue;
                    NSString *name=[(id)app respondsToSelector:@selector(localizedName)] ? [app localizedName] : nil;
                    names[bid]=([name isKindOfClass:NSString.class] && name.length) ? name : bid;
                }
            } @catch (NSException *exception) { /* allow removing saved entries */ }
            dispatch_async(dispatch_get_main_queue(),^{
                SwapFixAppPicker *vc=weakSelf;
                if (!vc) return;
                BOOL empty=!names.count;
                if (vc.legacyPreview) {
                    vc.candidates=SFImportCandidates(vc.legacyPreview,names);
                    if (vc.candidates.count<=SFMaxApps) vc.selected=[vc.candidates mutableCopy];
                    vc.navigationItem.rightBarButtonItem.enabled=vc.selected.count>0;
                } else for (NSString *bid in vc.selected) if (!names[bid]) names[bid]=bid;
                NSMutableArray *rows=[NSMutableArray array];
                NSArray *keys=vc.legacyPreview ? vc.candidates:names.allKeys;
                for (NSString *bid in keys) [rows addObject:@{@"bid":bid,@"name":names[bid]}];
                vc.apps=rows;
                [vc filter];
                if (vc.legacyPreview) return;
                if (empty && vc.view.window) SFAlert(vc,@"系统未返回第三方 App 清单，仍可取消已有选择。");
            });
        }
    });
}
- (void)filter {
    NSString *q=self.search.text;
    NSMutableArray *rows=[NSMutableArray array];
    for (NSDictionary *r in self.apps)
        if (!q.length || [r[@"bid"] localizedCaseInsensitiveContainsString:q] ||
            [r[@"name"] localizedCaseInsensitiveContainsString:q]) [rows addObject:r];
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b){
        BOOL x=[self.selected containsObject:a[@"bid"]],y=[self.selected containsObject:b[@"bid"]];
        return x==y ? [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]] : x ? NSOrderedAscending : NSOrderedDescending;
    }];
    self.visibleApps=rows;
    [self.tableView reloadData];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text { [self filter]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.visibleApps.count; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if (self.legacyPreview && self.apps) {
        if (!self.candidates.count) return @"未匹配到已安装的第三方主程序，未修改名单";
        return [NSString stringWithFormat:@"匹配 %lu / %lu · 已选 %lu / 3",(unsigned long)self.candidates.count,
            (unsigned long)[self.legacyPreview[@"ids"] count],(unsigned long)self.selected.count];
    }
    return self.apps ? [NSString stringWithFormat:@"已选 %lu / %d · 仅限第三方主程序",(unsigned long)self.selected.count,SFMaxApps] : @"正在读取 App…";
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"app"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"app"];
    NSDictionary *row=self.visibleApps[index.row];
    cell.textLabel.text=row[@"name"];
    cell.detailTextLabel.text=row[@"bid"];
    cell.accessoryType=[self.selected containsObject:row[@"bid"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    NSString *bid=self.visibleApps[index.row][@"bid"];
    NSMutableArray *next=[self.selected mutableCopy];
    if ([next containsObject:bid]) [next removeObject:bid];
    else if (next.count<SFMaxApps) [next addObject:bid];
    else { SFAlert(self,@"最多选择 3 个 App，请先取消一项。"); return; }
    if (self.legacyPreview) {
        self.selected=next;
        self.navigationItem.rightBarButtonItem.enabled=next.count>0;
        [self filter];
        return;
    }
    if (SFSave(self,next,[SFSettings()[@"enabled"] boolValue])) { self.selected=next; [self filter]; }
}
- (void)importSelection {
    if (!self.legacyPreview || !self.selected.count) return;
    NSArray *ids=[self.selected copy];
    NSString *message=[NSString stringWithFormat:@"%@\n\n仅替换 App 名单。名单变化时自动备份当前选择，保护保持关闭。", [ids componentsJoinedByString:@"\n"]];
    UIAlertController *sheet=[UIAlertController alertControllerWithTitle:@"导入以下 App？" message:message preferredStyle:UIAlertControllerStyleAlert];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"导入" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *reason=nil;
        if (!SFTarget() || ![self.legacyPreview isEqual:SFLegacyLocal(&reason)]) {
            SFAlert(self,reason ?: @"原版配置或设备已变化，请重新预览。"); return;
        }
        if (!SFMigrateList(SFConfigPath,SFUndoPath,501,self.baseline,self.candidates,ids,&reason)) {
            SFAlert(self,reason ?: @"导入失败"); return;
        }
        notify_post("com.swapfix.rh071.changed");
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
