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
                for (NSString *bid in vc.selected) if (!names[bid]) names[bid]=bid;
                NSMutableArray *rows=[NSMutableArray array];
                for (NSString *bid in names) [rows addObject:@{@"bid":bid,@"name":names[bid]}];
                vc.apps=rows;
                [vc filter];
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
    if (SFSave(self,next,[SFSettings()[@"enabled"] boolValue])) { self.selected=next; [self filter]; }
}
@end
