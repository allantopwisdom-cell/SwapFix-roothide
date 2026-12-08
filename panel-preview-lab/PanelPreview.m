/* Independent UIKit preview. No injection, daemon, actual preference access or policy. */
#import "PanelPreview.h"
#include "PanelModel.h"
#import "PanelPayload.h"
#include "../memorybackend-readonly/MemoryBackend.h"
static NSString *S(const char *s) { return [NSString stringWithUTF8String:s]; }
@interface SFPreviewController : UITableViewController <UISearchBarDelegate>
- (void)showPreview;
- (void)showPreviewAnimated:(BOOL)animated;
- (void)refreshFilter;
- (void)refreshObservation;
@end
@implementation SFPreviewController {
    SFPanelModel _model;
    UISearchBar *_search;
    NSArray<NSNumber *> *_visible;
    MBObservation _observation;
}
- (instancetype)init {
    self=[super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) _model=sf_defaults();
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=@"SwapFix 配置预览";
    // A non-presenting search bar keeps filtering independent of navigation transitions.
    _search=[[UISearchBar alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,56)];
    _search.delegate=self; _search.placeholder=@"搜索模拟 App";
    _search.accessibilityIdentifier=@"fixture-search";
    self.tableView.tableHeaderView=_search;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"预览 plist" style:UIBarButtonItemStylePlain target:self action:@selector(showPreview)];
    self.navigationItem.rightBarButtonItem.accessibilityIdentifier=@"fixture-preview";
    [self refreshObservation];
    [self refreshFilter];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshFilter];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    (void)searchBar; (void)searchText; [self refreshFilter];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }
- (void)refreshFilter {
    NSString *q=_search.text ?: @""; NSMutableArray *items=[NSMutableArray array];
    for (NSUInteger i=0;i<SF_APP_COUNT;i++) if (!q.length || [S(SF_APP_NAMES[i]) localizedCaseInsensitiveContainsString:q] || [S(SF_APP_IDS[i]) localizedCaseInsensitiveContainsString:q]) [items addObject:@(i)];
    _visible=[items copy]; [self.tableView reloadData];
}
- (void)refreshObservation {
    _observation=mb_observe();
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { (void)tableView; return 4; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; return section==0?SF_CAPACITY_COUNT:section==1?1:section==2?(NSInteger)_visible.count:section==3?4:0;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView; return section>=0 && section<4?@[@"Swap 容量（仅预览）",@"整 App 换出（仅预览）",@"后台保护（模拟名单）",@"实际内存观察（只读）"][(NSUInteger)section]:nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView; if(section==2) return [NSString stringWithFormat:@"已选择 %zu 个模拟 App。配置仅保存在本次预览内存中，不应用系统策略。",sf_selected_count(&_model)]; if(section==3) return @"统计仅反映当前进程可读取的数据；已分配 Swap 不代表容量上限，当前进程可用额度也不代表全系统可用内存。"; return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    (void)tableView;
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if(path.section==0 && path.row>=0 && path.row<SF_CAPACITY_COUNT) {
        cell.textLabel.text=S(SF_CAPACITY_LABELS[path.row]); cell.accessoryType=_model.capacity==(size_t)path.row?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
        cell.accessibilityIdentifier=[NSString stringWithFormat:@"fixture-capacity-%ld",(long)path.row];
    } else if(path.section==1 && path.row==0) {
        cell.textLabel.text=@"iPad 式整 App 换出（预览）"; UISwitch *control=[UISwitch new]; control.on=_model.swap_all;
        control.accessibilityIdentifier=@"fixture-swap-switch";
        [control addTarget:self action:@selector(toggleSwap:) forControlEvents:UIControlEventValueChanged]; cell.accessoryView=control; cell.selectionStyle=UITableViewCellSelectionStyleNone;
    } else if(path.section==2 && path.row>=0 && (NSUInteger)path.row<_visible.count) {
        NSUInteger i=_visible[(NSUInteger)path.row].unsignedIntegerValue;
        cell.textLabel.text=S(SF_APP_NAMES[i]); cell.detailTextLabel.text=S(SF_APP_IDS[i]); cell.accessoryType=_model.selected[i]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
        cell.accessibilityIdentifier=S(SF_APP_IDS[i]);
    } else if(path.section==3) {
        cell.detailTextLabel.numberOfLines=0;
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
        if(path.row==0) {
            cell.textLabel.text=@"Swap 读取状态";
            cell.detailTextLabel.text=S(mb_state_name(_observation.swap_state));
            cell.accessibilityIdentifier=@"observation-state";
        } else if(path.row==1) {
            cell.textLabel.text=@"已分配 / 已用 / 空闲 Swap";
            cell.detailTextLabel.text=_observation.swap_state==MB_AVAILABLE?
                [NSString stringWithFormat:@"%llu / %llu / %llu bytes",
                    (unsigned long long)_observation.allocated_swap_bytes,
                    (unsigned long long)_observation.used_swap_bytes,
                    (unsigned long long)_observation.free_swap_bytes]:@"不可读取";
            cell.accessibilityIdentifier=@"observation-swap";
        } else if(path.row==2) {
            cell.textLabel.text=@"当前进程内存额度";
            cell.detailTextLabel.text=_observation.process_headroom_available?
                [NSString stringWithFormat:@"%llu bytes",(unsigned long long)_observation.process_headroom_bytes]:@"不可读取";
            cell.accessibilityIdentifier=@"observation-headroom";
        } else if(path.row==3) {
            cell.textLabel.text=@"刷新只读统计";
            cell.detailTextLabel.text=@"系统策略未应用";
            cell.selectionStyle=UITableViewCellSelectionStyleDefault;
            cell.accessibilityIdentifier=@"observation-refresh";
        }
    }
    return cell;
}
- (void)toggleSwap:(UISwitch *)control { _model.swap_all=control.on; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if(path.section==0) sf_set_capacity(&_model,(size_t)path.row);
    else if(path.section==2 && path.row>=0 && (NSUInteger)path.row<_visible.count) { NSUInteger i=_visible[(NSUInteger)path.row].unsignedIntegerValue; sf_set_app(&_model,i,!_model.selected[i]); }
    else if(path.section==3 && path.row==3) { [self refreshObservation]; return; }
    [tableView reloadData];
}
- (void)showPreview { [self showPreviewAnimated:YES]; }
- (void)showPreviewAnimated:(BOOL)animated {
    UINavigationController *nav=self.navigationController;
    if (!nav || nav.topViewController!=self) return;
    [_search resignFirstResponder];
    NSError *error=nil; NSData *data=SFEncodePreview(&_model,NSPropertyListXMLFormat_v1_0,&error);
    NSString *xml=data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:error.localizedDescription;
    UIViewController *vc=[UIViewController new]; vc.title=@"测试配置（仅预览）";
    UITextView *text=[UITextView new]; text.editable=NO; text.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular]; text.text=xml;
    text.accessibilityIdentifier=@"fixture-xml"; vc.view=text; [nav pushViewController:vc animated:animated];
}
@end
UIViewController *SFMakePanelPreview(void) { return [[UINavigationController alloc] initWithRootViewController:[SFPreviewController new]]; }

#if TARGET_OS_SIMULATOR
static NSIndexPath *IP(NSInteger section, NSInteger row) { return [NSIndexPath indexPathForRow:row inSection:section]; }
static UITableViewCell *Cell(SFPreviewController *vc, NSInteger section, NSInteger row) { return [vc tableView:vc.tableView cellForRowAtIndexPath:IP(section,row)]; }
static void Select(SFPreviewController *vc, NSInteger section, NSInteger row) { [vc tableView:vc.tableView didSelectRowAtIndexPath:IP(section,row)]; }
static void Search(SFPreviewController *vc, NSString *q) {
    UISearchBar *search=(UISearchBar *)vc.tableView.tableHeaderView;
    search.text=q; [vc searchBar:search textDidChange:q];
}
NSDictionary *SFRunPanelPreviewTests(UINavigationController *nav) {
    NSMutableDictionary *results=[NSMutableDictionary dictionary];
    SFPreviewController *vc=(SFPreviewController *)nav.topViewController;
    if (![vc isKindOfClass:SFPreviewController.class]) return @{@"controllerType":@NO};
    [vc loadViewIfNeeded];
    results[@"initialLoad"]=@(vc.view.window!=nil && [vc numberOfSectionsInTableView:vc.tableView]==4 &&
        [vc tableView:vc.tableView numberOfRowsInSection:0]==5 && [vc tableView:vc.tableView numberOfRowsInSection:2]==4);
    results[@"defaultCapacity"]=@(Cell(vc,0,2).accessoryType==UITableViewCellAccessoryCheckmark);
    BOOL capacities=YES;
    for(NSInteger i=0;i<5;i++) {
        Select(vc,0,i);
        for(NSInteger j=0;j<5;j++) capacities &= (Cell(vc,0,j).accessoryType==(i==j?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone));
    }
    results[@"fiveCapacityChoices"]=@(capacities);
    Search(vc,@"rEaDeR");
    results[@"caseInsensitiveSearch"]=@([vc tableView:vc.tableView numberOfRowsInSection:2]==1 &&
        [Cell(vc,2,0).detailTextLabel.text isEqualToString:@"example.fixture.reader"]);
    Select(vc,2,0);
    Search(vc,@"no fixture matches");
    results[@"emptySearch"]=@([vc tableView:vc.tableView numberOfRowsInSection:2]==0);
    Search(vc,@"");
    results[@"selectionSurvivesSearch"]=@([vc tableView:vc.tableView numberOfRowsInSection:2]==4 &&
        Cell(vc,2,1).accessoryType==UITableViewCellAccessoryCheckmark);
    Select(vc,2,1);
    results[@"deselection"]=@(Cell(vc,2,1).accessoryType==UITableViewCellAccessoryNone);
    Select(vc,2,3);
    UISwitch *sw=(UISwitch *)Cell(vc,1,0).accessoryView;
    BOOL initialSwitch=[sw isKindOfClass:UISwitch.class] && sw.on;
    sw.on=NO; [sw sendActionsForControlEvents:UIControlEventValueChanged];
    results[@"switchAction"]=@(initialSwitch && ![(UISwitch *)Cell(vc,1,0).accessoryView isOn]);
    Select(vc,0,3);
    [vc showPreviewAnimated:NO];
    UIViewController *top=nav.topViewController; [top loadViewIfNeeded];
    UITextView *text=[top.view isKindOfClass:UITextView.class]?(UITextView *)top.view:nil;
    NSData *data=[text.text dataUsingEncoding:NSUTF8StringEncoding];
    id p=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL]:nil;
    NSDictionary *expected=@{@"swap_gb":@"3",@"swap_all_apps":@NO,@"protect_bids":@[@"example.fixture.music"]};
    results[@"previewNavigation"]=@(top!=vc && text!=nil && !text.editable);
    results[@"plistRoundTrip"]=@([p isKindOfClass:NSDictionary.class] && [p isEqual:expected]);
    UIViewController *popped=[nav popViewControllerAnimated:NO];
    results[@"returnNavigation"]=@(popped==top && nav.topViewController==vc && nav.viewControllers.count==1);
    results[@"returnModelState"]=@(Cell(vc,0,3).accessoryType==UITableViewCellAccessoryCheckmark &&
        Cell(vc,2,3).accessoryType==UITableViewCellAccessoryCheckmark && ![(UISwitch *)Cell(vc,1,0).accessoryView isOn]);
    BOOL repeated=YES;
    for(NSUInteger i=0;i<3;i++) {
        [vc showPreviewAnimated:NO];
        UIViewController *child=nav.topViewController;
        repeated &= child!=vc && nav.viewControllers.count==2;
        [nav popViewControllerAnimated:NO];
        repeated &= nav.topViewController==vc && nav.viewControllers.count==1;
    }
    results[@"repeatedNavigation"]=@(repeated);
    Search(vc,@"mUsIc");
    [vc showPreviewAnimated:NO];
    UIViewController *child=nav.topViewController;
    [vc showPreviewAnimated:NO];
    results[@"duplicatePushGuard"]=@(child!=vc && nav.topViewController==child && nav.viewControllers.count==2);
    [nav popViewControllerAnimated:NO];
    UISearchBar *bar=(UISearchBar *)vc.tableView.tableHeaderView;
    results[@"searchQueryAfterReturn"]=@([bar.text isEqualToString:@"mUsIc"] &&
        [vc tableView:vc.tableView numberOfRowsInSection:2]==1);
    results[@"filteredSelectionAfterReturn"]=@(Cell(vc,2,0).accessoryType==UITableViewCellAccessoryCheckmark &&
        [Cell(vc,2,0).detailTextLabel.text isEqualToString:@"example.fixture.music"]);
    Search(vc,@"");
    SFPreviewController *fresh=[SFPreviewController new]; [fresh loadViewIfNeeded];
    results[@"freshController"]=@(Cell(fresh,0,2).accessoryType==UITableViewCellAccessoryCheckmark &&
        Cell(fresh,2,3).accessoryType==UITableViewCellAccessoryNone && [(UISwitch *)Cell(fresh,1,0).accessoryView isOn]);
    results[@"observationSection"]=@([vc tableView:vc.tableView numberOfRowsInSection:3]==4 &&
        [Cell(vc,3,0).accessibilityIdentifier isEqual:@"observation-state"] &&
        Cell(vc,3,0).detailTextLabel.text.length>0);
    NSString *state=Cell(vc,3,0).detailTextLabel.text;
    NSString *swap=Cell(vc,3,1).detailTextLabel.text;
    results[@"observationUnavailableNoFakeBytes"]=@([state isEqual:@"available"]?
        [swap hasSuffix:@" bytes"]:[swap isEqual:@"不可读取"]);
    results[@"observationHeadroomLabel"]=@(Cell(vc,3,2).detailTextLabel.text.length>0 &&
        [Cell(vc,3,2).textLabel.text isEqual:@"当前进程内存额度"]);
    Select(vc,3,3);
    results[@"observationRefreshRetainsModel"]=@(Cell(vc,0,3).accessoryType==UITableViewCellAccessoryCheckmark &&
        Cell(vc,2,3).accessoryType==UITableViewCellAccessoryCheckmark &&
        ![(UISwitch *)Cell(vc,1,0).accessoryView isOn]);
    results[@"noPolicyClaim"]=@([Cell(vc,3,3).detailTextLabel.text isEqual:@"系统策略未应用"]);
    return results;
}
#endif
