/* Independent UIKit preview. No injection, daemon, actual preference access or policy. */
#import "PanelPreview.h"
#include "PanelModel.h"
static NSString *S(const char *s) { return [NSString stringWithUTF8String:s]; }
@interface SFPreviewController : UITableViewController <UISearchResultsUpdating>
- (void)showPreview;
@end
@implementation SFPreviewController {
    SFPanelModel _model;
    UISearchController *_search;
    NSArray<NSNumber *> *_visible;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; _model=sf_defaults(); self.title=@"SwapFix 配置预览";
    _search=[[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation=NO;
    _search.searchResultsUpdater=self; _search.searchBar.placeholder=@"搜索模拟 App";
    _search.searchBar.accessibilityIdentifier=@"fixture-search";
    self.navigationItem.searchController=_search; self.definesPresentationContext=YES;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"预览 plist" style:UIBarButtonItemStylePlain target:self action:@selector(showPreview)];
    self.navigationItem.rightBarButtonItem.accessibilityIdentifier=@"fixture-preview";
    [self updateSearchResultsForSearchController:_search];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller {
    NSString *q=controller.searchBar.text ?: @""; NSMutableArray *items=[NSMutableArray array];
    for (NSUInteger i=0;i<SF_APP_COUNT;i++) if (!q.length || [S(SF_APP_NAMES[i]) localizedCaseInsensitiveContainsString:q] || [S(SF_APP_IDS[i]) localizedCaseInsensitiveContainsString:q]) [items addObject:@(i)];
    _visible=[items copy]; [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { (void)tableView; return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; return section==0?SF_CAPACITY_COUNT:section==1?1:section==2?(NSInteger)_visible.count:0;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView; return section>=0 && section<3?@[@"Swap 容量",@"整 App 换出",@"后台保护（模拟名单）"][(NSUInteger)section]:nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView; if(section==2) return [NSString stringWithFormat:@"已选择 %zu 个模拟 App。配置仅保存在本次预览内存中，不应用系统策略。",sf_selected_count(&_model)]; return nil;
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
    }
    return cell;
}
- (void)toggleSwap:(UISwitch *)control { _model.swap_all=control.on; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if(path.section==0) sf_set_capacity(&_model,(size_t)path.row);
    else if(path.section==2 && path.row>=0 && (NSUInteger)path.row<_visible.count) { NSUInteger i=_visible[(NSUInteger)path.row].unsignedIntegerValue; sf_set_app(&_model,i,!_model.selected[i]); }
    [tableView reloadData];
}
- (void)showPreview {
    NSMutableArray *ids=[NSMutableArray array]; for(NSUInteger i=0;i<SF_APP_COUNT;i++) if(_model.selected[i]) [ids addObject:S(SF_APP_IDS[i])];
    NSDictionary *payload=@{@"swap_gb":S(SF_CAPACITY_VALUES[_model.capacity]),@"swap_all_apps":@(_model.swap_all),@"protect_bids":ids};
    NSError *error=nil; NSData *data=[NSPropertyListSerialization dataWithPropertyList:payload format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    NSString *xml=data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:error.localizedDescription;
    UIViewController *vc=[UIViewController new]; vc.title=@"测试配置（仅预览）";
    UITextView *text=[UITextView new]; text.editable=NO; text.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular]; text.text=xml;
    text.accessibilityIdentifier=@"fixture-xml"; vc.view=text; [self.navigationController pushViewController:vc animated:YES];
}
@end
UIViewController *SFMakePanelPreview(void) { return [[UINavigationController alloc] initWithRootViewController:[SFPreviewController new]]; }

#if TARGET_OS_SIMULATOR
static NSIndexPath *IP(NSInteger section, NSInteger row) { return [NSIndexPath indexPathForRow:row inSection:section]; }
static UITableViewCell *Cell(SFPreviewController *vc, NSInteger section, NSInteger row) { return [vc tableView:vc.tableView cellForRowAtIndexPath:IP(section,row)]; }
static void Select(SFPreviewController *vc, NSInteger section, NSInteger row) { [vc tableView:vc.tableView didSelectRowAtIndexPath:IP(section,row)]; }
static void Search(SFPreviewController *vc, NSString *q) {
    UISearchController *search=vc.navigationItem.searchController;
    search.searchBar.text=q; [vc updateSearchResultsForSearchController:search];
}
NSDictionary *SFRunPanelPreviewTests(UINavigationController *nav) {
    NSMutableDictionary *results=[NSMutableDictionary dictionary];
    SFPreviewController *vc=(SFPreviewController *)nav.topViewController;
    if (![vc isKindOfClass:SFPreviewController.class]) return @{@"controllerType":@NO};
    [vc loadViewIfNeeded];
    results[@"initialLoad"]=@(vc.view.window!=nil && [vc numberOfSectionsInTableView:vc.tableView]==3 &&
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
    [UIView setAnimationsEnabled:NO]; [vc showPreview];
    UIViewController *top=nav.topViewController; [top loadViewIfNeeded];
    UITextView *text=[top.view isKindOfClass:UITextView.class]?(UITextView *)top.view:nil;
    NSData *data=[text.text dataUsingEncoding:NSUTF8StringEncoding];
    id p=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL]:nil;
    NSDictionary *expected=@{@"swap_gb":@"3",@"swap_all_apps":@NO,@"protect_bids":@[@"example.fixture.music"]};
    results[@"previewNavigation"]=@(top!=vc && text!=nil && !text.editable);
    results[@"plistRoundTrip"]=@([p isKindOfClass:NSDictionary.class] && [p isEqual:expected]);
    [nav popViewControllerAnimated:NO]; [UIView setAnimationsEnabled:YES];
    results[@"returnNavigation"]=@(nav.topViewController==vc && Cell(vc,0,3).accessoryType==UITableViewCellAccessoryCheckmark && Cell(vc,2,3).accessoryType==UITableViewCellAccessoryCheckmark);
    SFPreviewController *fresh=[SFPreviewController new]; [fresh loadViewIfNeeded];
    results[@"freshController"]=@(Cell(fresh,0,2).accessoryType==UITableViewCellAccessoryCheckmark &&
        Cell(fresh,2,3).accessoryType==UITableViewCellAccessoryNone && [(UISwitch *)Cell(fresh,1,0).accessoryView isOn]);
    return results;
}
#endif
