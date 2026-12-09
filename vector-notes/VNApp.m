#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import "../noteful-presenter/vector/NFVectorCameraView.h"
#import "../noteful-presenter/vector/NFInkOutline.h"
#import <math.h>

typedef NS_ENUM(NSInteger, VNTool) { VNPen, VNHighlighter, VNEraser };

static NSArray<UIColor *> *VNColors(void) {
    return @[[UIColor colorWithRed:.10 green:.11 blue:.14 alpha:1],
        [UIColor colorWithRed:.10 green:.32 blue:.82 alpha:1],
        [UIColor colorWithRed:.80 green:.15 blue:.20 alpha:1],
        [UIColor colorWithRed:.52 green:.22 blue:.81 alpha:1],
        [UIColor colorWithRed:.96 green:.79 blue:.12 alpha:1],
        [UIColor colorWithRed:.12 green:.65 blue:.34 alpha:1]];
}
static UIColor *VNStrokeColor(NSDictionary *stroke) {
    NSArray *colors=VNColors();
    NSUInteger index=[stroke[@"color"] unsignedIntegerValue];
    UIColor *c=colors[MIN(index,colors.count-1)];
    return [c colorWithAlphaComponent:[stroke[@"marker"] boolValue] ? .30 : 1.0];
}
static CGPathRef VNPath(NSArray *samples, BOOL wet) CF_RETURNS_RETAINED {
    NSUInteger count=samples.count;
    if (!count) return NULL;
    // Keep the full stored stroke. For long gestures, sample evenly within
    // the existing engine's input limit, including the last point.
    NSUInteger n=MIN(count,2048);
    NSMutableData *data=[NSMutableData dataWithLength:n*sizeof(NFInkSample)];
    NFInkSample *buffer=data.mutableBytes;
    for (NSUInteger i=0;i<n;i++) {
        NSArray *p=samples[n==1?0:i*(count-1)/(n-1)];
        buffer[i]=(NFInkSample){CGPointMake([p[0] doubleValue],[p[1] doubleValue]),[p[2] doubleValue]};
    }
    return wet?NFCreateWetInkOutline(buffer,n):NFCreateInkOutline(buffer,n,NULL);
}
static CGPathRef VNOutline(NSArray *samples) CF_RETURNS_RETAINED {
    return VNPath(samples,NO);
}
static NSArray<NFVectorPaint *> *VNStrokePaints(NSDictionary *stroke, CGRect bounds) {
    NSArray *samples=stroke[@"points"];
    if(!samples.count)return @[];
    NSMutableArray *paints=[NSMutableArray array];
    BOOL marker=[stroke[@"marker"] boolValue];
    // Opaque pen pieces have small bounding boxes instead of one huge
    // fragment workload spanning all the empty space of a long stroke.
    NSUInteger step=marker?samples.count:24;
    for(NSUInteger i=0;i<samples.count;i+=step){
        NSUInteger start=i?i-1:0,end=MIN(samples.count,i+step);
        CGPathRef path=VNOutline([samples subarrayWithRange:NSMakeRange(start,end-start)]);
        if(!path)return nil;
        NFVectorPaint *p=[[NFVectorPaint alloc] initWithOutline:path color:VNStrokeColor(stroke).CGColor clip:bounds evenOdd:NO blend:NFVectorBlendNormal];
        CGPathRelease(path);if(!p)return nil;[paints addObject:p];
    }
    return paints;
}

@interface VNInputSurface : UIView
@property(nonatomic,copy) void (^pencilInput)(UITouch *, UIEvent *, NSInteger);
@end
@implementation VNInputSurface
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,0);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,1);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,2);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,3);
}
@end

@interface VNPageSlot : NSObject
@property(nonatomic,strong) UIView *clip;
@property(nonatomic,strong) NFVectorCameraView *canvas;
@property(nonatomic,strong) NFIndependentPage *base;
@property(nonatomic,strong) NFIndependentPage *scene;
@property(nonatomic,copy) NSString *key;
@property(nonatomic) NSUInteger index;
@property(nonatomic) BOOL preparing;
@end
@implementation VNPageSlot
@end

// A reusable, scrollable library/page list rather than an unbounded action sheet.
@interface VNList : UITableViewController
@property(nonatomic,copy) NSArray<NSString *> *names;
@property(nonatomic,copy) void (^selected)(NSUInteger);
@property(nonatomic,copy) void (^manage)(NSUInteger);
@end
@implementation VNList
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { (void)table;(void)section;return self.names.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    cell.textLabel.text=self.names[index.row];cell.accessoryType=self.manage?UITableViewCellAccessoryDetailButton:UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    void (^block)(NSUInteger)=self.selected;
    [self dismissViewControllerAnimated:YES completion:^{if(block)block(index.row);}];
}
- (void)tableView:(UITableView *)table accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)index {
    (void)table;void (^block)(NSUInteger)=self.manage;
    [self dismissViewControllerAnimated:YES completion:^{if(block)block(index.row);}];
}
@end

@interface VNLibraryCell : UICollectionViewCell
@property(nonatomic,strong) UIImageView *cover;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UILabel *detail;
@property(nonatomic,strong) UIButton *menu;
@property(nonatomic,copy) NSString *representedKey;
@end
@implementation VNLibraryCell
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.contentView.backgroundColor=UIColor.clearColor;
        _cover=[UIImageView new];_cover.backgroundColor=UIColor.whiteColor;_cover.contentMode=UIViewContentModeScaleAspectFit;
        _cover.layer.cornerRadius=5;_cover.layer.borderWidth=.5;_cover.layer.borderColor=[UIColor colorWithWhite:.75 alpha:1].CGColor;
        _cover.layer.shadowColor=UIColor.blackColor.CGColor;_cover.layer.shadowOpacity=.12;_cover.layer.shadowRadius=4;_cover.layer.shadowOffset=CGSizeMake(0,2);
        _nameLabel=[UILabel new];_nameLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];_nameLabel.numberOfLines=2;
        _detail=[UILabel new];_detail.font=[UIFont systemFontOfSize:12];_detail.textColor=UIColor.secondaryLabelColor;
        _menu=[UIButton buttonWithType:UIButtonTypeSystem];[_menu setImage:[UIImage systemImageNamed:@"ellipsis.circle"] forState:UIControlStateNormal];
        for(UIView *v in @[_cover,_nameLabel,_detail,_menu])[self.contentView addSubview:v];
    }return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];CGFloat w=self.bounds.size.width,h=self.bounds.size.height;
    _cover.frame=CGRectMake(3,3,w-6,h-64);_nameLabel.frame=CGRectMake(3,h-56,w-34,35);_detail.frame=CGRectMake(3,h-20,w-6,17);_menu.frame=CGRectMake(w-30,h-56,30,35);
}
- (void)prepareForReuse { [super prepareForReuse];_cover.image=nil;_representedKey=nil; }
@end
@interface VNLibrary : UICollectionViewController <UICollectionViewDelegateFlowLayout,UISearchResultsUpdating>
@property(nonatomic,copy) NSArray<NSDictionary *> *records;
@property(nonatomic,copy) void (^selected)(NSURL *);
@property(nonatomic,copy) void (^manage)(NSURL *);
@property(nonatomic,copy) void (^create)(BOOL);
@end
@implementation VNLibrary {
    NSArray<NSDictionary *> *_filtered;
    NSCache *_covers;
    dispatch_queue_t _thumbnailQueue;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Documents";
    self.collectionView.backgroundColor=[UIColor colorWithWhite:.95 alpha:1];
    [self.collectionView registerClass:VNLibraryCell.class forCellWithReuseIdentifier:@"document"];
    self.collectionView.alwaysBounceVertical=YES;_filtered=self.records;_covers=[NSCache new];_covers.countLimit=100;
    _thumbnailQueue=dispatch_queue_create("com.scinsta.vectornotes.library-covers",DISPATCH_QUEUE_SERIAL);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    UIBarButtonItem *add=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(newDocument)];
    UIBarButtonItem *import=[[UIBarButtonItem alloc] initWithTitle:@"Import" style:UIBarButtonItemStylePlain target:self action:@selector(importDocument)];
    self.navigationItem.rightBarButtonItems=@[add,import];
    UISearchController *search=[[UISearchController alloc] initWithSearchResultsController:nil];search.obscuresBackgroundDuringPresentation=NO;search.searchResultsUpdater=self;search.searchBar.placeholder=@"Search documents";
    self.navigationItem.searchController=search;self.navigationItem.hidesSearchBarWhenScrolling=NO;self.definesPresentationContext=YES;
}
- (void)close {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)newDocument {void (^block)(BOOL)=self.create;[self dismissViewControllerAnimated:YES completion:^{if(block)block(NO);}];}
- (void)importDocument {void (^block)(BOOL)=self.create;[self dismissViewControllerAnimated:YES completion:^{if(block)block(YES);}];}
- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *q=search.searchBar.text;
    _filtered=q.length?[self.records filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *d,NSDictionary *bindings){(void)bindings;return [d[@"title"] localizedCaseInsensitiveContainsString:q];}]]:self.records;
    [self.collectionView reloadData];
}
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section{(void)view;(void)section;return _filtered.count+1;}
- (CGSize)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)index{
    (void)layout;(void)index;CGFloat available=MAX(160,view.bounds.size.width-48);NSUInteger cols=MAX(2,(NSUInteger)floor((available+24)/200));CGFloat width=(available-24*(cols-1))/cols;
    return CGSizeMake(width,width*1.34+64);
}
- (UIEdgeInsets)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout insetForSectionAtIndex:(NSInteger)section{(void)view;(void)layout;(void)section;return UIEdgeInsetsMake(24,24,24,24);}
- (CGFloat)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout minimumLineSpacingForSectionAtIndex:(NSInteger)section{(void)view;(void)layout;(void)section;return 24;}
- (CGFloat)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout minimumInteritemSpacingForSectionAtIndex:(NSInteger)section{(void)view;(void)layout;(void)section;return 24;}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)index{
    VNLibraryCell *cell=[view dequeueReusableCellWithReuseIdentifier:@"document" forIndexPath:index];
    [cell.menu removeTarget:nil action:NULL forControlEvents:UIControlEventTouchUpInside];
    cell.menu.hidden=index.item==0;cell.cover.tintColor=[UIColor colorWithRed:.22 green:.39 blue:.65 alpha:1];cell.cover.image=nil;
    if(!index.item){cell.nameLabel.text=@"New";cell.detail.text=@"Create notebook";cell.cover.image=[UIImage systemImageNamed:@"plus.rectangle.on.rectangle"];cell.cover.contentMode=UIViewContentModeCenter;cell.representedKey=nil;return cell;}
    NSDictionary *d=_filtered[index.item-1];NSURL *folder=d[@"url"];NSString *key=folder.lastPathComponent;
    cell.representedKey=key;cell.nameLabel.text=d[@"title"];cell.detail.text=[NSString stringWithFormat:@"%@ pages",d[@"count"]?:@1];cell.cover.contentMode=UIViewContentModeScaleAspectFit;
    cell.menu.tag=index.item;[cell.menu addTarget:self action:@selector(menu:) forControlEvents:UIControlEventTouchUpInside];
    UIImage *cached=[_covers objectForKey:key];if(cached){cell.cover.image=cached;return cell;}
    NSNumber *pdfIndex=d[@"coverPDF"];NSCache *cache=_covers;__weak VNLibraryCell *weakCell=cell;
    dispatch_async(_thumbnailQueue,^{@autoreleasepool{
        // Thumbnail-only bitmap. The editor never uses this image.
        CGSize size=CGSizeMake(180,232);UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];format.scale=1;
        UIImage *image=[[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *ctx){
            [UIColor.whiteColor setFill];UIRectFill(CGRectMake(0,0,size.width,size.height));
            CGPDFDocumentRef doc=pdfIndex.unsignedIntegerValue?CGPDFDocumentCreateWithURL((__bridge CFURLRef)[folder URLByAppendingPathComponent:@"source.pdf"]):NULL;
            CGPDFPageRef page=doc?CGPDFDocumentGetPage(doc,pdfIndex.unsignedIntegerValue):NULL;
            if(page){
                CGContextRef c=ctx.CGContext;CGContextSaveGState(c);CGContextTranslateCTM(c,0,size.height);CGContextScaleCTM(c,1,-1);
                CGContextConcatCTM(c,CGPDFPageGetDrawingTransform(page,kCGPDFCropBox,CGRectMake(0,0,size.width,size.height),0,YES));CGContextDrawPDFPage(c,page);CGContextRestoreGState(c);
            }else{
                [[UIColor colorWithWhite:.93 alpha:1] setStroke];for(CGFloat y=36;y<size.height;y+=17){UIBezierPath *line=[UIBezierPath bezierPath];[line moveToPoint:CGPointMake(14,y)];[line addLineToPoint:CGPointMake(size.width-14,y)];line.lineWidth=.5;[line stroke];}
            }
            if(doc)CGPDFDocumentRelease(doc);
        }];
        [cache setObject:image forKey:key];dispatch_async(dispatch_get_main_queue(),^{VNLibraryCell *c=weakCell;if([c.representedKey isEqual:key])c.cover.image=image;});
    }});return cell;
}
- (void)menu:(UIButton *)button{if(button.tag<1||button.tag>_filtered.count)return;NSURL *folder=_filtered[button.tag-1][@"url"];void (^block)(NSURL *)=self.manage;[self dismissViewControllerAnimated:YES completion:^{if(block)block(folder);}];}
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)index{
    [view deselectItemAtIndexPath:index animated:YES];if(!index.item){[self newDocument];return;}NSURL *folder=_filtered[index.item-1][@"url"];void (^block)(NSURL *)=self.selected;
    [self dismissViewControllerAnimated:YES completion:^{if(block)block(folder);}];
}
@end

@interface VNEditor : UIViewController <UIDocumentPickerDelegate,UIGestureRecognizerDelegate>
@end
@implementation VNEditor {
    NFVectorCameraView *_canvas;
    VNInputSurface *_inputSurface;
    UIView *_documentView;
    NSMutableDictionary<NSString *,VNPageSlot *> *_slots;
    NSMutableArray<NSValue *> *_pageRects;
    CGRect _documentCamera;
    NSUInteger _documentGeneration;
    BOOL _layoutInProgress;
    UIScrollView *_tabScroll;
    UIStackView *_tabs;
    NSMutableArray<NSURL *> *_openTabs;
    NSMutableDictionary<NSString *,NSString *> *_tabTitles;
    NSMutableDictionary<NSString *,NSValue *> *_tabCameras;
    dispatch_queue_t _pageQueue;
    UIStackView *_toolbar;
    UISegmentedControl *_tools, *_widths, *_palette;
    UILabel *_pageLabel;
    CAShapeLayer *_liveInk;
    CALayer *_wetGroup, *_outputWetGroup;
    NSUInteger _wetFrozen, _buildGeneration;
    NSMutableArray<CALayer *> *_pendingWet, *_pendingOutputWet;
    dispatch_queue_t _sceneQueue;
    NSCache *_strokeGeometry;
    BOOL _building, _buildPending;
    NSUInteger _installedBuild;
    NSString *_scenePageKey;
    NSMutableArray<NSArray *> *_samples;
    NSMutableArray<NSDictionary *> *_strokes;
    NSMutableArray<NSArray *> *_undo, *_redo;
    NSMutableDictionary<NSString *,NSArray *> *_pages;
    NSMutableArray<NSString *> *_pageOrder;
    NSMutableDictionary<NSString *,NSNumber *> *_pdfPages;
    BOOL _legacyPages;
    dispatch_queue_t _inkWriteQueue;
    NSUInteger _saveGeneration;
    UIWindow *_outputWindow;
    NFVectorCameraView *_outputCanvas;
    NFIndependentPage *_outputBase;
    CAShapeLayer *_outputInk;
    UIButton *_presentButton;
    NSUInteger _outputPreviewRevision;
    NSMutableDictionary<NSString *,NFVectorPaint *> *_paintCache;
    NSURL *_root, *_folder;
    NSString *_title;
    CGPDFDocumentRef _pdf;
    NFIndependentPage *_base;
    CGRect _model, _pinchStart, _panStart;
    CGPoint _anchor;
    CGSize _oldSize;
    NSUInteger _pageNumber, _pageCount, _revision, _previewRevision;
    NSUInteger _colorIndex;
    BOOL _presenting, _drawing, _previewPending;
    VNTool _tool;
    CADisplayLink *_inkTick;
    CFTimeInterval _lastPresent;
    NSMutableArray<NSNumber *> *_frameIntervals;
}
- (BOOL)prefersStatusBarHidden { return NO; }
- (BOOL)prefersHomeIndicatorAutoHidden { return NO; }
- (void)dealloc { if (_pdf) CGPDFDocumentRelease(_pdf); }
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)alert:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"VectorNotes" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithRed:.16 green:.25 blue:.39 alpha:1];
    _documentView=[[UIView alloc] initWithFrame:self.view.bounds];_documentView.backgroundColor=[UIColor colorWithWhite:.79 alpha:1];_documentView.clipsToBounds=YES;
    [self.view addSubview:_documentView];
    _canvas=[[NFVectorCameraView alloc] initWithFrame:_documentView.bounds device:MTLCreateSystemDefaultDevice()];
    if (!_canvas) { [self alert:@"Metal is unavailable on this device."]; return; }
    _canvas.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _canvas.multipleTouchEnabled=YES;
    _canvas.preferredFramesPerSecond=MIN(120,UIScreen.mainScreen.maximumFramesPerSecond);
    _slots=[NSMutableDictionary dictionary];_pageRects=[NSMutableArray array];
    _openTabs=[NSMutableArray array];_tabTitles=[NSMutableDictionary dictionary];_tabCameras=[NSMutableDictionary dictionary];
    _pageQueue=dispatch_queue_create("com.scinsta.vectornotes.page-preparation",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));
    _inputSurface=[[VNInputSurface alloc] initWithFrame:_documentView.bounds];_inputSurface.backgroundColor=UIColor.clearColor;_inputSurface.multipleTouchEnabled=YES;[_documentView addSubview:_inputSurface];
    // The same MTKView, two-in-flight driver and camera mailbox as the fixture.
    for (UIGestureRecognizer *g in [_canvas.gestureRecognizers copy]) [_canvas removeGestureRecognizer:g];
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinch:)];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.maximumNumberOfTouches=1;pan.minimumNumberOfTouches=1;
    for (UIGestureRecognizer *g in @[pinch,pan]) {
        g.allowedTouchTypes=@[@(UITouchTypeDirect)];g.delegate=self;[_inputSurface addGestureRecognizer:g];
    }
    _liveInk=[CAShapeLayer layer]; _liveInk.fillColor=UIColor.blackColor.CGColor;
    _liveInk.fillRule=kCAFillRuleNonZero; [_canvas.layer addSublayer:_liveInk];
    __weak VNEditor *weakSelf=self;
    _inputSurface.pencilInput=^(UITouch *t,UIEvent *e,NSInteger phase){[weakSelf input:t event:e phase:phase];};
    _canvas.didPresentFrame=^(uint64_t revision,CFTimeInterval cameraTime,CFTimeInterval presented) {
        (void)cameraTime;
        VNEditor *s=weakSelf;if (!s||presented<=0) return;
        if (s->_previewRevision && revision>=s->_previewRevision) {
            [s clearPresentedWet:s->_pendingWet revision:revision];s->_previewRevision=0;
        }
        if (s->_lastPresent && presented-s->_lastPresent<.25) {
            [s->_frameIntervals addObject:@((presented-s->_lastPresent)*1000)];
            if (s->_frameIntervals.count>10000) [s->_frameIntervals removeObjectsInRange:NSMakeRange(0,1000)];
        }
        s->_lastPresent=presented;
    };
    _frameIntervals=[NSMutableArray array];
    _inkTick=[CADisplayLink displayLinkWithTarget:self selector:@selector(updatePreview)];
    _inkTick.preferredFramesPerSecond=MIN(120,UIScreen.mainScreen.maximumFramesPerSecond);[_inkTick addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _inkTick.paused=YES;
    _root=[[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Notebooks" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:_root withIntermediateDirectories:YES attributes:nil error:nil];
    _paintCache=[NSMutableDictionary dictionary];
    _sceneQueue=dispatch_queue_create("com.scinsta.vectornotes.scene",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));
    _strokeGeometry=[NSCache new];_strokeGeometry.countLimit=4096;
    _pendingWet=[NSMutableArray array];_pendingOutputWet=[NSMutableArray array];
    _inkWriteQueue=dispatch_queue_create("com.scinsta.vectornotes.ink-writes",DISPATCH_QUEUE_SERIAL);
    _tools=[[UISegmentedControl alloc] initWithItems:@[@"Pen",@"Marker",@"Erase"]];_tools.selectedSegmentIndex=0;
    [_tools addTarget:self action:@selector(toolChanged) forControlEvents:UIControlEventValueChanged];
    _widths=[[UISegmentedControl alloc] initWithItems:@[@"S",@"M",@"L"]];_widths.selectedSegmentIndex=1;
    _palette=[[UISegmentedControl alloc] initWithItems:@[@"●",@"●",@"●",@"●",@"●",@"●"]];
    for(NSUInteger i=0;i<VNColors().count;i++) {
        UIImage *swatch=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(18,18)] imageWithActions:^(UIGraphicsImageRendererContext *c){
            [VNColors()[i] setFill];[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1,1,16,16)] fill];(void)c;
        }];
        [_palette setImage:[swatch imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forSegmentAtIndex:i];
    }
    _palette.selectedSegmentIndex=0;
    [_palette addTarget:self action:@selector(colorChanged) forControlEvents:UIControlEventValueChanged];
    _pageLabel=[UILabel new];_pageLabel.font=[UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    UIStackView *top=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Library" action:@selector(library)],_tools,_palette,_widths,[self button:@"Undo" action:@selector(undo)],[self button:@"Redo" action:@selector(redo)]]];
    _presentButton=[self button:@"Present" action:@selector(togglePresenter)];
    UIStackView *bottom=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Import PDF" action:@selector(importPDF)],[self button:@"◀" action:@selector(previous)],_pageLabel,[self button:@"▶" action:@selector(next)],[self button:@"Pages" action:@selector(pageList)],[self button:@"Fit" action:@selector(fit)],_presentButton]];
    for(UIStackView *row in @[top,bottom]) {row.spacing=8;row.alignment=UIStackViewAlignmentCenter;row.distribution=UIStackViewDistributionEqualSpacing;}
    _tabs=[[UIStackView alloc] init];_tabs.axis=UILayoutConstraintAxisHorizontal;_tabs.spacing=3;_tabs.alignment=UIStackViewAlignmentFill;
    _tabScroll=[UIScrollView new];_tabScroll.showsHorizontalScrollIndicator=NO;_tabScroll.backgroundColor=[UIColor colorWithRed:.16 green:.25 blue:.39 alpha:1];
    _tabs.translatesAutoresizingMaskIntoConstraints=NO;[_tabScroll addSubview:_tabs];
    [NSLayoutConstraint activateConstraints:@[[_tabs.leadingAnchor constraintEqualToAnchor:_tabScroll.contentLayoutGuide.leadingAnchor constant:6],[_tabs.trailingAnchor constraintEqualToAnchor:_tabScroll.contentLayoutGuide.trailingAnchor constant:-6],[_tabs.topAnchor constraintEqualToAnchor:_tabScroll.contentLayoutGuide.topAnchor],[_tabs.bottomAnchor constraintEqualToAnchor:_tabScroll.contentLayoutGuide.bottomAnchor],[_tabs.heightAnchor constraintEqualToAnchor:_tabScroll.frameLayoutGuide.heightAnchor]]];
    [_tabScroll.heightAnchor constraintEqualToConstant:36].active=YES;
    _toolbar=[[UIStackView alloc] initWithArrangedSubviews:@[_tabScroll,top,bottom]];
    _toolbar.axis=UILayoutConstraintAxisVertical;_toolbar.spacing=8;_toolbar.layoutMargins=UIEdgeInsetsMake(8,12,8,12);_toolbar.layoutMarginsRelativeArrangement=YES;
    _toolbar.backgroundColor=[UIColor colorWithWhite:.97 alpha:1];_toolbar.layer.cornerRadius=0;
    _toolbar.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:_toolbar];
    [NSLayoutConstraint activateConstraints:@[[_toolbar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[_toolbar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[_toolbar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenDidConnectNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenDidDisconnectNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(displayChanged:) name:UIScreenModeDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    NSString *last=[NSUserDefaults.standardUserDefaults stringForKey:@"lastNotebook"];
    if (last.length && [NSFileManager.defaultManager fileExistsAtPath:[[_root URLByAppendingPathComponent:last] URLByAppendingPathComponent:@"notes.json"].path]) [self openFolder:[_root URLByAppendingPathComponent:last]];
    else [self newNotebook:nil];
    dispatch_async(dispatch_get_main_queue(),^{if(self.view.window&&!self.presentedViewController)[self library];});
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_canvas) return;
    CGFloat top=CGRectGetMaxY(_toolbar.frame);
    _documentView.frame=CGRectMake(0,top,self.view.bounds.size.width,MAX(1,self.view.bounds.size.height-top-self.view.safeAreaInsets.bottom));
    _inputSurface.frame=_documentView.bounds;
    CGSize size=_documentView.bounds.size;
    if (!CGSizeEqualToSize(size,_oldSize)&&size.width>0&&size.height>0) { _oldSize=size;[self fit]; }
    else [self layoutDocument];
}
- (NSString *)pageKey { return (_pageNumber>0&&_pageNumber<=_pageOrder.count)?_pageOrder[_pageNumber-1]:nil; }
- (NSURL *)inkURL:(NSString *)key folder:(NSURL *)folder {
    return [[folder URLByAppendingPathComponent:@"Ink" isDirectory:YES] URLByAppendingPathComponent:[key stringByAppendingString:@".json"]];
}
- (BOOL)writeJSON:(id)object to:(NSURL *)url error:(NSError **)error {
    NSData *data=[NSJSONSerialization dataWithJSONObject:object options:0 error:error];
    return data&&[data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (BOOL)save {
    ++_saveGeneration;
    if(_inkWriteQueue)dispatch_sync(_inkWriteQueue, ^{});
    if (!_folder||!_pages||!_strokes||!self.pageKey) return YES;
    _pages[self.pageKey]=[_strokes copy];
    NSError *error=nil;
    NSURL *ink=[_folder URLByAppendingPathComponent:@"Ink" isDirectory:YES];
    BOOL ok=[NSFileManager.defaultManager createDirectoryAtURL:ink withIntermediateDirectories:YES attributes:nil error:&error];
    // Migration writes every legacy page before replacing its original manifest.
    if(ok && _legacyPages) {
        for(NSString *key in _pages) if(![self writeJSON:_pages[key] to:[self inkURL:key folder:_folder] error:&error]) {ok=NO;break;}
    } else if(ok) ok=[self writeJSON:_pages[self.pageKey] to:[self inkURL:self.pageKey folder:_folder] error:&error];
    NSDictionary *data=@{@"version":@2,@"title":_title?:@"Notebook",@"count":@(_pageCount),@"current":@(_pageNumber),@"order":_pageOrder,@"pdfPages":_pdfPages};
    if(ok) ok=[self writeJSON:data to:[_folder URLByAppendingPathComponent:@"notes.json"] error:&error];
    if(!ok) {[self alert:error.localizedDescription?:@"Could not save notebook."];return NO;}
    _legacyPages=NO;return YES;
}
- (void)scheduleInkSave {
    if(!_folder||!_strokes||!self.pageKey)return;
    if(_legacyPages){[self save];return;}
    NSUInteger generation=++_saveGeneration;
    NSArray *snapshot=[_strokes copy];NSString *key=self.pageKey;
    NSURL *url=[self inkURL:key folder:_folder];_pages[key]=snapshot;
    __weak VNEditor *weak=self;
    // Persist the latest completed gesture off the drawing/render thread.
    dispatch_async(_inkWriteQueue,^{
        VNEditor *e=weak;if(!e)return;
        NSError *error=nil;BOOL ok=[e writeJSON:snapshot to:url error:&error];
        if(!ok)dispatch_async(dispatch_get_main_queue(),^{if(generation==e->_saveGeneration)[e alert:error.localizedDescription?:@"Could not save ink."];});
    });
}
- (void)backgrounded:(NSNotification *)note { (void)note;if(!_drawing)[self save]; }
- (void)newNotebook:(NSURL *)pdfURL {
    if(_drawing||![self save])return;
    NSURL *folder=[_root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error=nil;NSFileManager *fm=NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) { [self alert:error.localizedDescription];return; }
    CGPDFDocumentRef pdf=NULL;
    if(pdfURL) {
        NSURL *dest=[folder URLByAppendingPathComponent:@"source.pdf"];
        if([fm copyItemAtURL:pdfURL toURL:dest error:&error]) pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)dest);
        if(!pdf||!CGPDFDocumentGetNumberOfPages(pdf)||CGPDFDocumentIsEncrypted(pdf)&&!CGPDFDocumentIsUnlocked(pdf)) {
            if(pdf)CGPDFDocumentRelease(pdf);[fm removeItemAtURL:folder error:nil];
            [self alert:error.localizedDescription?:@"The PDF is empty, locked or invalid."];return;
        }
    }
    if(_pdf)CGPDFDocumentRelease(_pdf);_pdf=pdf;
    _folder=folder;_title=pdfURL?pdfURL.lastPathComponent.stringByDeletingPathExtension:@"Untitled notebook";
    _pages=[NSMutableDictionary dictionary];_pageOrder=[NSMutableArray array];_pdfPages=[NSMutableDictionary dictionary];_legacyPages=NO;
    _pageCount=pdf?CGPDFDocumentGetNumberOfPages(pdf):1;_pageNumber=1;
    for(NSUInteger i=1;i<=_pageCount;i++){NSString *key=NSUUID.UUID.UUIDString;[_pageOrder addObject:key];if(pdf)_pdfPages[key]=@(i);}
    [self resetDocument];[self registerTab];[self loadPage];if([self save])[NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
}
- (void)openFolder:(NSURL *)folder {
    if(_drawing||![self save])return;
    if(_folder&&!CGRectIsEmpty(_documentCamera))_tabCameras[_folder.lastPathComponent]=[NSValue valueWithCGRect:_documentCamera];
    NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
    NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if (![d isKindOfClass:NSDictionary.class]) {[self alert:@"Could not read notebook."];return;}
    CGPDFDocumentRef pdf=NULL;
    NSURL *source=[folder URLByAppendingPathComponent:@"source.pdf"];
    if([NSFileManager.defaultManager fileExistsAtPath:source.path]) {
        pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)source);
        if(!pdf||!CGPDFDocumentGetNumberOfPages(pdf)||CGPDFDocumentIsEncrypted(pdf)&&!CGPDFDocumentIsUnlocked(pdf)){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Could not read the notebook PDF."];return;}
    }
    NSMutableArray *order=[NSMutableArray array];NSMutableDictionary *mapping=[NSMutableDictionary dictionary];
    BOOL legacy=[d[@"version"] integerValue]<2;
    if(legacy){
        NSUInteger count=MAX(1,[d[@"count"] unsignedIntegerValue]);
        for(NSUInteger i=1;i<=count;i++){NSString *key=[NSString stringWithFormat:@"%lu",(unsigned long)i];[order addObject:key];if(pdf&&i<=CGPDFDocumentGetNumberOfPages(pdf))mapping[key]=@(i);}
    }else{
        if(![d[@"order"] isKindOfClass:NSArray.class]||![d[@"pdfPages"] isKindOfClass:NSDictionary.class]){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Invalid notebook manifest."];return;}
        for(id key in d[@"order"]) {
            if(![key isKindOfClass:NSString.class]||![key length]||[key containsString:@"/"]||[key isEqual:@"."]||[key isEqual:@".."]||[order containsObject:key]){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Invalid page identity."];return;}
            [order addObject:key];id index=d[@"pdfPages"][key];if([index isKindOfClass:NSNumber.class])mapping[key]=index;
        }
        if(!order.count){if(pdf)CGPDFDocumentRelease(pdf);[self alert:@"Notebook has no pages."];return;}
    }
    if(_pdf)CGPDFDocumentRelease(_pdf);_pdf=pdf;_folder=folder;_title=[d[@"title"] isKindOfClass:NSString.class]?d[@"title"]:@"Notebook";
    _legacyPages=legacy;_pages=legacy&&[d[@"pages"] isKindOfClass:NSDictionary.class]?[d[@"pages"] mutableCopy]:[NSMutableDictionary dictionary];
    _pageOrder=order;_pdfPages=mapping;_pageCount=order.count;_pageNumber=MAX(1,MIN(_pageCount,[d[@"current"] unsignedIntegerValue]));
    [NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
    [self resetDocument];[self registerTab];[self loadPage];
    NSValue *saved=_tabCameras[folder.lastPathComponent];if(saved){_documentCamera=saved.CGRectValue;[self layoutDocument];}
}
- (NSArray *)inkForKey:(NSString *)key {
    NSArray *cached=_pages[key];if(cached)return cached;
    NSURL *url=[self inkURL:key folder:_folder];
    if(![NSFileManager.defaultManager fileExistsAtPath:url.path])return @[];
    NSData *raw=[NSData dataWithContentsOfURL:url];id data=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if(![data isKindOfClass:NSArray.class])return nil;
    return data;
}
- (CGPDFPageRef)currentPDFPage {
    NSUInteger index=[_pdfPages[self.pageKey] unsignedIntegerValue];
    return _pdf&&index&&index<=CGPDFDocumentGetNumberOfPages(_pdf)?CGPDFDocumentGetPage(_pdf,index):NULL;
}
- (void)registerTab {
    if(!_folder)return;if(![_openTabs containsObject:_folder])[_openTabs addObject:_folder];
    _tabTitles[_folder.lastPathComponent]=_title?:@"Notebook";[self refreshTabs];
}
- (void)refreshTabs {
    for(UIView *v in [_tabs.arrangedSubviews copy]){[_tabs removeArrangedSubview:v];[v removeFromSuperview];}
    for(NSUInteger i=0;i<_openTabs.count;i++){
        NSURL *folder=_openTabs[i];BOOL active=[folder isEqual:_folder];
        UIButton *b=[self button:_tabTitles[folder.lastPathComponent]?:@"Notebook" action:@selector(switchTab:)];
        b.tag=i;b.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;b.contentEdgeInsets=UIEdgeInsetsMake(0,12,0,8);
        b.backgroundColor=active?UIColor.whiteColor:[UIColor colorWithRed:.23 green:.35 blue:.52 alpha:1];[b setTitleColor:active?[UIColor colorWithRed:.13 green:.24 blue:.39 alpha:1]:UIColor.whiteColor forState:UIControlStateNormal];
        UIButton *close=[self button:@"×" action:@selector(closeTab:)];close.tag=i;[close setTitleColor:active?UIColor.darkGrayColor:UIColor.whiteColor forState:UIControlStateNormal];[close.widthAnchor constraintEqualToConstant:28].active=YES;
        UIStackView *tab=[[UIStackView alloc] initWithArrangedSubviews:@[b,close]];tab.backgroundColor=b.backgroundColor;tab.layer.cornerRadius=6;tab.clipsToBounds=YES;
        [b.widthAnchor constraintLessThanOrEqualToConstant:210].active=YES;[_tabs addArrangedSubview:tab];
    }
}
- (void)switchTab:(UIButton *)button {
    if(_drawing||button.tag>=_openTabs.count)return;NSURL *folder=_openTabs[button.tag];if([folder isEqual:_folder])return;
    if(_folder)_tabCameras[_folder.lastPathComponent]=[NSValue valueWithCGRect:_documentCamera];[self openFolder:folder];
}
- (void)closeTab:(UIButton *)button {
    if(_drawing||button.tag>=_openTabs.count)return;NSURL *folder=_openTabs[button.tag];BOOL active=[folder isEqual:_folder];
    if(active&&![self save])return;
    if(active&&_openTabs.count>1){NSURL *next=_openTabs[button.tag==0?1:button.tag-1];[self openFolder:next];if([_folder isEqual:folder])return;}
    [_openTabs removeObject:folder];[self refreshTabs];if(active&&!_openTabs.count)[self library];
}
- (CGRect)boundsForKey:(NSString *)key {
    NSUInteger index=[_pdfPages[key] unsignedIntegerValue];CGPDFPageRef page=_pdf&&index&&index<=CGPDFDocumentGetNumberOfPages(_pdf)?CGPDFDocumentGetPage(_pdf,index):NULL;
    if(!page)return CGRectMake(0,0,840,1080);
    CGRect box=CGPDFPageGetBoxRect(page,kCGPDFCropBox);if(abs(CGPDFPageGetRotationAngle(page))%180==90)box.size=CGSizeMake(box.size.height,box.size.width);
    return box.size.width>0&&box.size.height>0?CGRectMake(0,0,840,840*box.size.height/box.size.width):CGRectMake(0,0,840,1080);
}
- (void)resetDocument {
    ++_documentGeneration;
    for(VNPageSlot *slot in _slots.allValues){slot.canvas.paused=YES;[slot.clip removeFromSuperview];}
    [_slots removeAllObjects];[_pageRects removeAllObjects];
    CGFloat y=18;for(NSString *key in _pageOrder){CGRect b=[self boundsForKey:key];b.origin=CGPointMake(0,y);[_pageRects addObject:[NSValue valueWithCGRect:b]];y+=b.size.height+18;}
    _documentCamera=CGRectZero;
    [_canvas installPage:nil revision:++_revision];
}
- (VNPageSlot *)makeSlot:(NSUInteger)index canvas:(NFVectorCameraView *)canvas {
    if(index>=_pageOrder.count)return nil;
    NSString *key=_pageOrder[index];VNPageSlot *slot=[VNPageSlot new];slot.key=key;slot.index=index;
    slot.clip=[[UIView alloc] initWithFrame:CGRectZero];slot.clip.backgroundColor=UIColor.whiteColor;slot.clip.clipsToBounds=YES;
    slot.canvas=canvas?:[[NFVectorCameraView alloc] initWithFrame:_documentView.bounds device:_canvas.device];
    slot.canvas.userInteractionEnabled=NO;slot.canvas.autoresizingMask=UIViewAutoresizingNone;
    for(UIGestureRecognizer *g in [slot.canvas.gestureRecognizers copy])[slot.canvas removeGestureRecognizer:g];
    [slot.clip addSubview:slot.canvas];[_documentView insertSubview:slot.clip belowSubview:_inputSurface];_slots[key]=slot;return slot;
}
- (void)prepareSlot:(VNPageSlot *)slot {
    if(!slot||slot.preparing||slot.scene||slot.key==nil)return;
    slot.preparing=YES;NSUInteger generation=_documentGeneration;NSString *key=slot.key;NSURL *folder=_folder;
    CGRect bounds=[self boundsForKey:key];NSUInteger pdfIndex=[_pdfPages[key] unsignedIntegerValue];
    NSArray *cached=_pages[key];NSURL *inkURL=[self inkURL:key folder:folder];id<MTLDevice> device=_canvas.device;NSCache *cache=_strokeGeometry;
    __weak VNEditor *weak=self;
    dispatch_async(_pageQueue,^{@autoreleasepool{
        NSArray *ink=cached;if(!ink){NSData *raw=[NSData dataWithContentsOfURL:inkURL];ink=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:@[];}
        if(![ink isKindOfClass:NSArray.class])ink=nil;
        CGPDFDocumentRef doc=pdfIndex?CGPDFDocumentCreateWithURL((__bridge CFURLRef)[folder URLByAppendingPathComponent:@"source.pdf"]):NULL;
        CGPDFPageRef page=doc?CGPDFDocumentGetPage(doc,pdfIndex):NULL;
        NFIndependentPage *base=ink&&(!pdfIndex||page)?[[NFIndependentPage alloc] initWithDevice:device bounds:bounds paper:UIColor.whiteColor.CGColor PDFPage:page ink:@[] error:nil]:nil;
        if(doc)CGPDFDocumentRelease(doc);
        NSMutableArray *paints=[NSMutableArray array];BOOL ok=base!=nil;
        for(NSDictionary *stroke in ink){NSString *ck=[NSString stringWithFormat:@"%@/%@/%@",folder.lastPathComponent,key,stroke[@"id"]];NSArray *p=[cache objectForKey:ck];if(!p){p=VNStrokePaints(stroke,bounds);if(p)[cache setObject:p forKey:ck];}if(!p){ok=NO;break;}[paints addObjectsFromArray:p];}
        NFIndependentPage *scene=ok?[base pageByReplacingInk:paints error:nil]:nil;
        dispatch_async(dispatch_get_main_queue(),^{VNEditor *e=weak;if(!e||generation!=e->_documentGeneration||e->_slots[key]!=slot)return;
            slot.preparing=NO;if(!scene)return;slot.base=base;slot.scene=scene;slot.canvas.hidden=NO;[slot.canvas installPage:scene revision:++e->_revision];
            [e layoutDocument];
        });
    }});
}
- (void)layoutDocument {
    if(_layoutInProgress||CGRectIsEmpty(_documentCamera)||!_pageRects.count)return;_layoutInProgress=YES;
    CGSize size=_documentView.bounds.size;CGRect camera=_documentCamera;CGFloat sx=size.width/camera.size.width,sy=size.height/camera.size.height;
    CGRect visible=CGRectInset(camera,0,-camera.size.height*.6);NSMutableSet *keep=[NSMutableSet set];
    for(NSUInteger i=0;i<_pageRects.count;i++){
        CGRect page=_pageRects[i].CGRectValue;if(!CGRectIntersectsRect(page,visible)&&i+1!=_pageNumber)continue;
        NSString *key=_pageOrder[i];[keep addObject:key];VNPageSlot *slot=_slots[key];
        if(!slot){slot=[self makeSlot:i canvas:i+1==_pageNumber?_canvas:nil];if(i+1!=_pageNumber)[self prepareSlot:slot];}
        CGRect rect=CGRectMake((page.origin.x-camera.origin.x)*sx,(page.origin.y-camera.origin.y)*sy,page.size.width*sx,page.size.height*sy);
        CGRect clipped=CGRectIntersection(rect,_documentView.bounds);BOOL shown=!CGRectIsNull(clipped)&&!CGRectIsEmpty(clipped);
        slot.clip.hidden=!shown;slot.canvas.paused=!shown;slot.canvas.hidden=!slot.scene;
        if(shown){
            [CATransaction begin];[CATransaction setDisableActions:YES];slot.clip.frame=clipped;
            // The drawable remains viewport-sized even when the page clips.
            slot.canvas.frame=CGRectMake(-clipped.origin.x,-clipped.origin.y,size.width,size.height);
            [CATransaction commit];
            slot.canvas.viewport=CGRectOffset(camera,-page.origin.x,-page.origin.y);
        }else if(i+1==_pageNumber){slot.canvas.frame=CGRectMake(0,0,size.width,size.height);slot.canvas.viewport=CGRectOffset(camera,-page.origin.x,-page.origin.y);}
    }
    for(NSString *key in [_slots.allKeys copy])if(![keep containsObject:key]){VNPageSlot *slot=_slots[key];slot.canvas.paused=YES;[slot.clip removeFromSuperview];[_slots removeObjectForKey:key];}
    _layoutInProgress=NO;[self syncOutputCamera];[self positionAllWet];
}
- (NSUInteger)pageAtDocumentY:(CGFloat)y {
    CGFloat best=CGFLOAT_MAX;NSUInteger result=_pageNumber;
    for(NSUInteger i=0;i<_pageRects.count;i++){CGRect r=_pageRects[i].CGRectValue;CGFloat d=y<CGRectGetMinY(r)?CGRectGetMinY(r)-y:(y>CGRectGetMaxY(r)?y-CGRectGetMaxY(r):0);if(d<best){best=d;result=i+1;}}
    return result;
}
- (void)activateVisiblePage:(NSUInteger)n {
    if(n==_pageNumber||n<1||n>_pageCount||_drawing)return;
    NSString *key=_pageOrder[n-1];VNPageSlot *slot=_slots[key];if(!slot.scene)return;
    if(![self inkForKey:key])return;
    // Existing pending geometry must be retained before changing the active page.
    if(_building||_buildPending)return;
    [self scheduleInkSave];[self clearAllWet];_pageNumber=n;_strokes=[[self inkForKey:key] mutableCopy];_model=[self boundsForKey:key];_base=slot.base;
    _canvas.didPresentFrame=nil;_canvas=slot.canvas;[_canvas.layer addSublayer:_liveInk];[self configurePresentCallback:_canvas];_scenePageKey=key;
    _undo=[NSMutableArray array];_redo=[NSMutableArray array];[self prepareOutputPage];if(_outputCanvas)[self rebuild];
    _pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];
    [self layoutDocument];
}
- (void)configurePresentCallback:(NFVectorCameraView *)canvas {
    __weak VNEditor *weak=self;__weak NFVectorCameraView *weakCanvas=canvas;
    canvas.didPresentFrame=^(uint64_t revision,CFTimeInterval cameraTime,CFTimeInterval presented){(void)cameraTime;VNEditor *e=weak;if(!e||e->_canvas!=weakCanvas||presented<=0)return;
        if(e->_previewRevision&&revision>=e->_previewRevision){[e clearPresentedWet:e->_pendingWet revision:revision];e->_previewRevision=0;}
    };
}
- (void)loadPage {
    ++_buildGeneration;_scenePageKey=nil;
    [self clearAllWet];_drawing=NO;_liveInk.path=NULL;_outputInk.path=NULL;_previewRevision=0;_previewPending=NO;_inkTick.paused=YES;_base=nil;
    NSArray *ink=[self inkForKey:self.pageKey];
    _strokes=[ink mutableCopy];
    if(!ink){[_canvas installPage:nil revision:++_revision];if(_outputCanvas)[_outputCanvas installPage:nil revision:_revision];[self alert:@"Page ink could not be read. It has not been overwritten."];return;}
    _undo=[NSMutableArray array];_redo=[NSMutableArray array];[_paintCache removeAllObjects];
    CGPDFPageRef pdf=[self currentPDFPage];
    _model=CGRectMake(0,0,840,1080);
    if (pdf) {
        CGRect box=CGPDFPageGetBoxRect(pdf,kCGPDFCropBox);
        int rotation=CGPDFPageGetRotationAngle(pdf);
        if (abs(rotation)%180==90) box.size=CGSizeMake(box.size.height,box.size.width);
        if (box.size.width>0&&box.size.height>0) _model=CGRectMake(0,0,840,840*box.size.height/box.size.width);
    }
    NSError *error=nil;
    _base=[[NFIndependentPage alloc] initWithDevice:_canvas.device bounds:_model paper:UIColor.whiteColor.CGColor PDFPage:pdf ink:@[] error:&error];
    if (!_base) { [self alert:error.localizedDescription?:@"The page renderer could not be prepared."];return; }
    VNPageSlot *slot=_slots[self.pageKey];if(!slot){slot=[self makeSlot:_pageNumber-1 canvas:_canvas];}else if(slot.canvas!=_canvas){_canvas.didPresentFrame=nil;_canvas=slot.canvas;}
    slot.base=_base;[self configurePresentCallback:_canvas];[_canvas.layer addSublayer:_liveInk];
    [self prepareOutputPage];[self rebuild];[self fit];_pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];
}
- (void)clearPresentedWet:(NSMutableArray<CALayer *> *)layers revision:(NSUInteger)revision {
    for(CALayer *layer in [layers copy]){
        NSUInteger rev=(NSUInteger)layer.name.longLongValue;
        if(rev&&rev<=revision){[layer removeFromSuperlayer];[layers removeObject:layer];}
    }
}
- (void)clearAllWet {
    [_wetGroup removeFromSuperlayer];[_outputWetGroup removeFromSuperlayer];_wetGroup=nil;_outputWetGroup=nil;
    for(CALayer *layer in _pendingWet)[layer removeFromSuperlayer];
    for(CALayer *layer in _pendingOutputWet)[layer removeFromSuperlayer];
    [_pendingWet removeAllObjects];[_pendingOutputWet removeAllObjects];
}
- (BOOL)rebuild {
    if(!_base||!_strokes)return NO;
    ++_buildGeneration;_buildPending=YES;
    [self startSceneBuild];return YES;
}
- (void)startSceneBuild {
    if(_building||!_buildPending||!_base||!_strokes)return;
    _building=YES;_buildPending=NO;
    NSUInteger generation=_buildGeneration;NSString *key=[self.pageKey copy];NSURL *folder=_folder;
    NFIndependentPage *base=_base,*outBase=_outputBase;
    CGRect bounds=_model;NSArray *strokes=[_strokes copy];NSCache *cache=_strokeGeometry;
    __weak VNEditor *weak=self;
    dispatch_async(_sceneQueue,^{
        @autoreleasepool {
            NSMutableArray *paints=[NSMutableArray array];BOOL ok=YES;
            for(NSDictionary *stroke in strokes){
                NSString *cacheKey=[NSString stringWithFormat:@"%@/%@/%@",folder.lastPathComponent,key,stroke[@"id"]];
                NSArray *p=[cache objectForKey:cacheKey];
                if(!p){p=VNStrokePaints(stroke,bounds);if(p)[cache setObject:p forKey:cacheKey];}
                if(!p){ok=NO;break;}[paints addObjectsFromArray:p];
            }
            NSError *error=nil;
            NFIndependentPage *scene=ok?[base pageByReplacingInk:paints error:&error]:nil;
            NFIndependentPage *external=scene&&outBase?[outBase pageByReplacingInk:paints error:&error]:nil;
            dispatch_async(dispatch_get_main_queue(),^{
                VNEditor *e=weak;if(!e)return;e->_building=NO;
                if(generation==e->_buildGeneration&&base==e->_base&&[key isEqual:e.pageKey]&&[folder isEqual:e->_folder]){
                    if(scene){
                        NSUInteger rev=++e->_revision;
                        [e->_canvas installPage:scene revision:rev];
                        e->_scenePageKey=key;e->_installedBuild=generation;
                        VNPageSlot *slot=e->_slots[key];slot.base=base;slot.scene=scene;slot.canvas.hidden=NO;
                        for(CALayer *l in e->_pendingWet)l.name=[NSString stringWithFormat:@"%lu",(unsigned long)rev];
                        e->_previewRevision=rev;
                        if(external&&outBase==e->_outputBase&&e->_outputCanvas){
                            [e->_outputCanvas installPage:external revision:rev];
                            for(CALayer *l in e->_pendingOutputWet)l.name=[NSString stringWithFormat:@"%lu",(unsigned long)rev];
                            e->_outputPreviewRevision=rev;
                        }
                    } else [e alert:error.localizedDescription?:@"Could not prepare the page geometry. Ink has been retained."];
                }
                [e startSceneBuild];
            });
        }
    });
}
- (void)fit {
    if(!_pageRects.count||_pageNumber<1||_pageNumber>_pageRects.count)return;
    CGSize size=_documentView.bounds.size;if(size.width<=0||size.height<=0)return;
    CGRect page=_pageRects[_pageNumber-1].CGRectValue;
    CGFloat w=page.size.width*1.06,h=w*size.height/size.width;
    _documentCamera=CGRectMake(CGRectGetMidX(page)-w/2,page.origin.y-12,w,h);
    [self layoutDocument];
}
- (CGPoint)modelPoint:(CGPoint)p {
    CGRect v=_canvas.viewport;CGSize s=_canvas.bounds.size;
    return CGPointMake(v.origin.x+p.x*v.size.width/s.width,v.origin.y+p.y*v.size.height/s.height);
}
- (void)boundCamera {
    CGFloat w=_documentCamera.size.width,h=_documentCamera.size.height;
    CGFloat total=CGRectGetMaxY(_pageRects.lastObject.CGRectValue)+18;
    _documentCamera.origin.y=MAX(-h*.15,MIN(_documentCamera.origin.y,MAX(0,total-h)+h*.15));
    CGFloat margin=MAX(0,w-840)/2;
    _documentCamera.origin.x=MAX(-margin-w*.1,MIN(_documentCamera.origin.x,840-w+margin+w*.1));
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { (void)g;return !_drawing; }
- (void)pinch:(UIPinchGestureRecognizer *)g {
    if(_drawing||CGRectIsEmpty(_documentCamera))return;CGPoint p=[g locationInView:_inputSurface];CGSize s=_inputSurface.bounds.size;
    CGPoint u=CGPointMake(p.x/s.width,p.y/s.height);
    if(g.state==UIGestureRecognizerStateBegan){_pinchStart=_documentCamera;_anchor=CGPointMake(_documentCamera.origin.x+u.x*_documentCamera.size.width,_documentCamera.origin.y+u.y*_documentCamera.size.height);}
    if(g.state==UIGestureRecognizerStateBegan||g.state==UIGestureRecognizerStateChanged){
        CGFloat w=fmax(840./32,fmin(840*1.5,_pinchStart.size.width/MAX(.01,g.scale))),h=w*s.height/s.width;
        _documentCamera=CGRectMake(_anchor.x-u.x*w,_anchor.y-u.y*h,w,h);[self boundCamera];[self layoutDocument];
    }else if(g.state==UIGestureRecognizerStateEnded){[self activateVisiblePage:[self pageAtDocumentY:CGRectGetMidY(_documentCamera)]];}
}
- (void)pan:(UIPanGestureRecognizer *)g {
    if(_drawing||CGRectIsEmpty(_documentCamera))return;
    if(g.state==UIGestureRecognizerStateBegan)_panStart=_documentCamera;
    if(g.state==UIGestureRecognizerStateBegan||g.state==UIGestureRecognizerStateChanged){
        CGPoint d=[g translationInView:_inputSurface];CGSize s=_inputSurface.bounds.size;
        _documentCamera=CGRectOffset(_panStart,-d.x*_panStart.size.width/s.width,-d.y*_panStart.size.height/s.height);
        [self boundCamera];[self layoutDocument];
    }else if(g.state==UIGestureRecognizerStateEnded){[self activateVisiblePage:[self pageAtDocumentY:CGRectGetMidY(_documentCamera)]];}
}
- (void)toolChanged { _tool=(VNTool)_tools.selectedSegmentIndex; }
- (void)colorChanged { _colorIndex=(NSUInteger)_palette.selectedSegmentIndex; }
- (CGFloat)diameter:(UITouch *)t {
    NSUInteger width=(NSUInteger)_widths.selectedSegmentIndex;
    CGFloat base=_tool==VNHighlighter?(CGFloat[]){9,16,26}[width]:(CGFloat[]){1.5,3,6}[width];
    if (_tool==VNPen && t.maximumPossibleForce>0) base*=.55+.9*MIN(1,t.force/t.maximumPossibleForce);
    return base;
}
- (void)rememberUndo {[_undo addObject:[_strokes copy]];if(_undo.count>100)[_undo removeObjectAtIndex:0];[_redo removeAllObjects];}
- (void)input:(UITouch *)touch event:(UIEvent *)event phase:(NSInteger)phase {
    if (phase==0) {
        CGPoint location=[touch locationInView:_inputSurface];CGFloat y=_documentCamera.origin.y+location.y*_documentCamera.size.height/MAX(1,_inputSurface.bounds.size.height);
        NSUInteger n=[self pageAtDocumentY:y];if(n!=_pageNumber)[self activateVisiblePage:n];if(n!=_pageNumber)return;
    }
    if(!_strokes||!_base)return;
    if (phase==0) {
        CGPoint p=[self modelPoint:[touch locationInView:_canvas]];
        if (!CGRectContainsPoint(_model,p)) return;
        // Do not reject the next stroke merely because the preceding GPU frame is pending.
        _drawing=YES;_samples=[NSMutableArray array];_liveInk.path=NULL;_inkTick.paused=NO;_wetFrozen=0;
        _wetGroup=[self newWetGroupIn:_canvas];_outputWetGroup=_outputCanvas?[self newWetGroupIn:_outputCanvas]:nil;
        if (_tool==VNEraser) [self rememberUndo];
    }
    if (!_drawing) return;
    if (phase==3) {
        if (_tool==VNEraser&&_undo.count) {_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];}
        [_wetGroup removeFromSuperlayer];[_outputWetGroup removeFromSuperlayer];_wetGroup=nil;_outputWetGroup=nil;
        _drawing=NO;_liveInk.path=NULL;_outputInk.path=NULL;_inkTick.paused=YES;return;
    }
    NSArray *points=[event coalescedTouchesForTouch:touch]?:@[touch];
    for (UITouch *t in points) {
        CGPoint p=[self modelPoint:[t locationInView:_canvas]];
        if (_tool==VNEraser) {
            CGFloat radius=15*_canvas.viewport.size.width/_canvas.bounds.size.width;
            CGRect probe=CGRectInset(CGRectMake(p.x,p.y,0,0),-radius,-radius);
            NSIndexSet *hit=[_strokes indexesOfObjectsPassingTest:^BOOL(NSDictionary *s,NSUInteger idx,BOOL *stop){
                (void)idx;(void)stop;
                (void)probe;NSArray *prev=nil;
                for(NSArray *sample in s[@"points"]){
                    CGFloat x=[sample[0] doubleValue],y=[sample[1] doubleValue],r=radius+[sample[2] doubleValue]*.5;
                    if(hypot(x-p.x,y-p.y)<=r)return YES;
                    if(prev){CGFloat ax=[prev[0] doubleValue],ay=[prev[1] doubleValue],dx=x-ax,dy=y-ay;
                        CGFloat t=MAX(0,MIN(1,((p.x-ax)*dx+(p.y-ay)*dy)/MAX(1e-9,dx*dx+dy*dy)));
                        if(hypot(p.x-ax-t*dx,p.y-ay-t*dy)<=r)return YES;}
                    prev=sample;
                }
                return NO;
            }];
            if(hit.count){[_strokes removeObjectsAtIndexes:hit];[self rebuild];}
        } else {
            NSArray *last=_samples.lastObject;
            if (last && hypot([last[0] doubleValue]-p.x,[last[1] doubleValue]-p.y)<.04) continue;
            [_samples addObject:@[@(p.x),@(p.y),@([self diameter:t])]];_previewPending=YES;
        }
    }
    if(phase==1&&_previewPending)[self updatePreview];
    if(phase==2){
        _drawing=NO;_inkTick.paused=YES;
        if(_tool!=VNEraser&&_samples.count){
            [self updatePreview];[self rememberUndo];
            NSDictionary *stroke=@{@"id":NSUUID.UUID.UUIDString,@"points":[_samples copy],@"color":@(_colorIndex),@"marker":@(_tool==VNHighlighter)};
            [_strokes addObject:stroke];
            if(_wetGroup)[_pendingWet addObject:_wetGroup];if(_outputWetGroup)[_pendingOutputWet addObject:_outputWetGroup];
            _wetGroup=nil;_outputWetGroup=nil;[self rebuild];
        }
        if(_wetGroup){[_wetGroup removeFromSuperlayer];_wetGroup=nil;}if(_outputWetGroup){[_outputWetGroup removeFromSuperlayer];_outputWetGroup=nil;}
        [self scheduleInkSave];
    }
}
- (CALayer *)newWetGroupIn:(NFVectorCameraView *)canvas {
    CALayer *group=[CALayer layer];group.anchorPoint=CGPointZero;group.position=CGPointZero;group.bounds=_model;
    group.masksToBounds=YES;group.opacity=_tool==VNHighlighter?.30:1.0;
    group.allowsGroupOpacity=YES;[canvas.layer addSublayer:group];[self positionWet:group canvas:canvas];return group;
}
- (void)positionWet:(CALayer *)group canvas:(NFVectorCameraView *)canvas {
    if(!group||!canvas)return;CGRect v=canvas.viewport;CGSize size=canvas.bounds.size;
    if(v.size.width<=0||v.size.height<=0)return;
    CGFloat sx=size.width/v.size.width,sy=size.height/v.size.height;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    group.affineTransform=CGAffineTransformMake(sx,0,0,sy,-v.origin.x*sx,-v.origin.y*sy);
    [CATransaction commit];
}
- (void)positionAllWet {
    [self positionWet:_wetGroup canvas:_canvas];for(CALayer *l in _pendingWet)[self positionWet:l canvas:_canvas];
    [self positionWet:_outputWetGroup canvas:_outputCanvas];for(CALayer *l in _pendingOutputWet)[self positionWet:l canvas:_outputCanvas];
}
- (void)setWetPath:(CGPathRef)path index:(NSUInteger)index group:(CALayer *)group {
    if(!group||!path)return;
    CAShapeLayer *layer=index<group.sublayers.count?(CAShapeLayer *)group.sublayers[index]:nil;
    if(!layer){layer=[CAShapeLayer layer];layer.fillRule=kCAFillRuleNonZero;layer.fillColor=[VNColors()[_colorIndex] colorWithAlphaComponent:1].CGColor;
        layer.contentsScale=UIScreen.mainScreen.scale;layer.anchorPoint=CGPointZero;[group addSublayer:layer];}
    CGRect b=CGRectInset(CGPathGetPathBoundingBox(path),-1,-1);layer.bounds=b;layer.position=b.origin;layer.path=path;
}
- (void)updatePreview {
    if(!_previewPending||!_samples.count||_tool==VNEraser)return;
    _previewPending=NO;
    // Freeze complete small segments; only the last segment is regenerated.
    // Never run CGPath boolean normalization in the live input loop.
    const NSUInteger block=24;
    [CATransaction begin];[CATransaction setDisableActions:YES];
    while(_wetFrozen+block<_samples.count){
        NSUInteger start=_wetFrozen?_wetFrozen-1:0,end=_wetFrozen+block;
        CGPathRef path=VNPath([_samples subarrayWithRange:NSMakeRange(start,end-start)],YES);
        if(path){[self setWetPath:path index:_wetFrozen/block group:_wetGroup];[self setWetPath:path index:_wetFrozen/block group:_outputWetGroup];CGPathRelease(path);}
        _wetFrozen+=block;
    }
    NSUInteger start=_wetFrozen?_wetFrozen-1:0;
    CGPathRef tail=VNPath([_samples subarrayWithRange:NSMakeRange(start,_samples.count-start)],YES);
    if(tail){[self setWetPath:tail index:_wetFrozen/block group:_wetGroup];[self setWetPath:tail index:_wetFrozen/block group:_outputWetGroup];CGPathRelease(tail);}
    [CATransaction commit];
}
- (void)undo {if(!_undo.count||_drawing)return;[_redo addObject:[_strokes copy]];_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];[self scheduleInkSave];}
- (void)redo {if(!_redo.count||_drawing)return;[_undo addObject:[_strokes copy]];_strokes=[_redo.lastObject mutableCopy];[_redo removeLastObject];[self rebuild];[self scheduleInkSave];}
- (void)goToPage:(NSUInteger)n {
    if(_drawing||n<1||n>_pageCount||n==_pageNumber||![self save])return;
    if(![self inkForKey:_pageOrder[n-1]]){[self alert:@"Could not read destination page."];return;}
    _pageNumber=n;[self resetDocument];[self loadPage];[self save];
}
- (void)previous {[self goToPage:_pageNumber-1];}
- (void)next {[self goToPage:_pageNumber+1];}
- (void)insertPage:(BOOL)duplicate {
    if(_drawing||![self save])return;
    NSString *key=NSUUID.UUID.UUIDString;NSUInteger index=_pageNumber;
    NSArray *ink=duplicate?[_strokes copy]:@[];
    NSError *error=nil;
    if(![self writeJSON:ink to:[self inkURL:key folder:_folder] error:&error]){[self alert:error.localizedDescription];return;}
    [_pageOrder insertObject:key atIndex:index];
    if(duplicate&&_pdfPages[self.pageKey])_pdfPages[key]=_pdfPages[self.pageKey];
    _pages[key]=ink;_pageCount=_pageOrder.count;_pageNumber=index+1;[self resetDocument];[self loadPage];[self save];
}
- (void)addPage {[self insertPage:NO];}
- (void)movePage:(NSInteger)delta {
    NSInteger dest=(NSInteger)_pageNumber+delta;
    if(_drawing||dest<1||dest>(NSInteger)_pageCount||![self save])return;
    NSString *key=self.pageKey;[_pageOrder removeObjectAtIndex:_pageNumber-1];[_pageOrder insertObject:key atIndex:dest-1];_pageNumber=dest;[self resetDocument];[self loadPage];
    _pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];[self save];
}
- (void)deletePage {
    if(_pageCount<=1||_drawing)return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Delete this page?" message:@"The stored ink file is retained for recovery." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){
        if(![self save])return;
        NSString *key=self.pageKey;[_pageOrder removeObject:key];[_pdfPages removeObjectForKey:key];[_pages removeObjectForKey:key];
        _pageCount=_pageOrder.count;_pageNumber=MIN(_pageNumber,_pageCount);[self resetDocument];[self loadPage];[self save];
    }]];[self presentViewController:a animated:YES completion:nil];
}
- (void)pageActions {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Page actions" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Insert blank after" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self insertPage:NO];}]];
    [a addAction:[UIAlertAction actionWithTitle:@"Duplicate" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self insertPage:YES];}]];
    if(_pageNumber>1)[a addAction:[UIAlertAction actionWithTitle:@"Move earlier" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self movePage:-1];}]];
    if(_pageNumber<_pageCount)[a addAction:[UIAlertAction actionWithTitle:@"Move later" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self movePage:1];}]];
    if(_pageCount>1)[a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){[self deletePage];}]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)showList:(VNList *)list {
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];nav.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)pageList {
    if(_drawing||![self save])return;
    VNList *list=[VNList new];list.title=_title;NSMutableArray *names=[NSMutableArray arrayWithObject:@"＋ Insert blank page after current"];
    for(NSUInteger i=0;i<_pageOrder.count;i++)[names addObject:[NSString stringWithFormat:@"%@Page %lu · %@",i+1==_pageNumber?@"✓  ":@"",(unsigned long)i+1,_pdfPages[_pageOrder[i]]?@"PDF":@"Blank"]];
    list.names=names;__weak VNEditor *weak=self;
    list.selected=^(NSUInteger i){if(!i)[weak addPage];else [weak goToPage:i];};
    list.manage=^(NSUInteger i){VNEditor *e=weak;if(!e)return;if(!i){[e addPage];return;}[e goToPage:i];if(e->_pageNumber==i)[e pageActions];};
    [self showList:list];
}
- (UIScreen *)externalScreen {
    for(UIScreen *screen in UIScreen.screens)if(screen!=UIScreen.mainScreen)return screen;
    return nil;
}
- (void)stopOutput {
    [_outputWetGroup removeFromSuperlayer];_outputWetGroup=nil;for(CALayer *l in _pendingOutputWet)[l removeFromSuperlayer];[_pendingOutputWet removeAllObjects];
    _outputCanvas.paused=YES;_outputWindow.hidden=YES;_outputWindow.rootViewController=nil;
    _outputInk=nil;_outputCanvas=nil;_outputBase=nil;_outputWindow=nil;_outputPreviewRevision=0;
    _presenting=NO;[_presentButton setTitle:@"Present" forState:UIControlStateNormal];
}
- (void)prepareOutputPage {
    if(!_outputCanvas)return;
    NSError *error=nil;
    // Separate PDF preparation resources for the two camera drivers.
    _outputBase=[[NFIndependentPage alloc] initWithDevice:_outputCanvas.device bounds:_model paper:UIColor.whiteColor.CGColor PDFPage:[self currentPDFPage] ink:@[] error:&error];
    _outputInk.path=NULL;_outputPreviewRevision=0;
    if(!_outputBase){[self stopOutput];[self alert:error.localizedDescription?:@"Could not prepare external display."];}
}
- (void)syncOutputCamera {
    if(!_outputCanvas||CGRectIsEmpty(_model))return;
    CGSize size=_outputCanvas.bounds.size;if(size.width<=0||size.height<=0)return;
    CGRect v=_canvas.viewport;
    CGFloat w=MIN(v.size.width,_model.size.width),h=w*size.height/size.width;
    CGFloat x=CGRectGetMidX(v)-w/2;
    CGFloat y=v.origin.y;
    x=MAX(CGRectGetMinX(_model),MIN(x,CGRectGetMaxX(_model)-w));
    y=h>=_model.size.height?CGRectGetMidY(_model)-h/2:MAX(CGRectGetMinY(_model),MIN(y,CGRectGetMaxY(_model)-h));
    _outputCanvas.viewport=CGRectMake(x,y,w,h);[self positionAllWet];
}
- (void)startOutput {
    UIScreen *screen=[self externalScreen];
    if(!screen){[self alert:@"Connect an external display or AirPlay receiver first."];return;}
    // HDMI contract: prefer a physical 1920x1080 mode, with full display bounds, matching the existing Noteful presenter.
    for(UIScreenMode *mode in screen.availableModes){
        if(mode.size.width==1920&&mode.size.height==1080){if(screen.currentMode!=mode)screen.currentMode=mode;break;}
    }
    screen.overscanCompensation=UIScreenOverscanCompensationNone;
    _outputWindow=[[UIWindow alloc] initWithFrame:screen.bounds];_outputWindow.screen=screen;_outputWindow.frame=screen.bounds;
    UIViewController *controller=[UIViewController new];controller.view.backgroundColor=UIColor.blackColor;
    _outputWindow.rootViewController=controller;
    _outputCanvas=[[NFVectorCameraView alloc] initWithFrame:controller.view.bounds device:_canvas.device];
    if(!_outputCanvas){[self stopOutput];[self alert:@"External Metal output unavailable."];return;}
    _outputCanvas.autoresizingMask=UIViewAutoresizingNone;
    _outputCanvas.userInteractionEnabled=NO;_outputCanvas.preferredFramesPerSecond=MIN(60,screen.maximumFramesPerSecond);
    [controller.view addSubview:_outputCanvas];_outputInk=[CAShapeLayer layer];[_outputCanvas.layer addSublayer:_outputInk];
    __weak VNEditor *weak=self;
    _outputCanvas.didPresentFrame=^(uint64_t rev,CFTimeInterval cameraTime,CFTimeInterval presented){
        (void)cameraTime;VNEditor *e=weak;if(e&&presented>0&&e->_outputPreviewRevision&&rev>=e->_outputPreviewRevision&&!e->_drawing){[e clearPresentedWet:e->_pendingOutputWet revision:rev];e->_outputPreviewRevision=0;}
    };
    _outputWindow.hidden=NO;[controller.view layoutIfNeeded];[self layoutOutput];
    _presenting=YES;[_presentButton setTitle:@"Stop" forState:UIControlStateNormal];
    [self prepareOutputPage];[self rebuild];[self syncOutputCamera];[self positionAllWet];
}
- (void)layoutOutput {
    if(!_outputCanvas||!_outputWindow)return;
    CGRect b=_outputWindow.rootViewController.view.bounds;
    CGFloat w=MIN(b.size.width,b.size.height*16.0/9.0),h=w*9.0/16.0;
    if(w<=0||h<=0)return;
    // Preserve aspect ratio even when a receiver reports asymmetric overscan insets.
    _outputCanvas.frame=CGRectMake(CGRectGetMidX(b)-w/2,CGRectGetMidY(b)-h/2,w,h);
    [self syncOutputCamera];[self positionAllWet];
}
- (void)displayChanged:(NSNotification *)note {
    (void)note;if(!_presenting)return;
    if(![self externalScreen]||_outputWindow.screen!=[self externalScreen]){[self stopOutput];return;}
    _outputWindow.frame=_outputWindow.screen.bounds;[_outputWindow layoutIfNeeded];[self layoutOutput];
}
- (void)togglePresenter {
    if(_drawing)return;if(_presenting)[self stopOutput];else [self startOutput];
}
- (void)importPDF {
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePDF] asCopy:YES];
    picker.delegate=self;picker.allowsMultipleSelection=NO;[self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;if(!urls.count)return;NSURL *url=urls.firstObject;BOOL access=[url startAccessingSecurityScopedResource];
    [self newNotebook:url];if(access)[url stopAccessingSecurityScopedResource];
}
- (void)renameFolder:(NSURL *)folder {
    if(![self save])return;
    NSURL *url=[folder URLByAppendingPathComponent:@"notes.json"];
    NSData *raw=[NSData dataWithContentsOfURL:url];NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if(![d isKindOfClass:NSDictionary.class])return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Rename notebook" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=d[@"title"];}];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){
        NSString *name=[a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(!name.length)return;
        NSMutableDictionary *manifest=[d mutableCopy];manifest[@"title"]=name;NSError *error=nil;
        if([self writeJSON:manifest to:url error:&error]){if([folder isEqual:_folder])_title=name;_tabTitles[folder.lastPathComponent]=name;[self refreshTabs];}else [self alert:error.localizedDescription];
    }]];[self presentViewController:a animated:YES completion:nil];
}
- (void)notebookActions:(NSURL *)folder {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Notebook actions" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Rename" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self renameFolder:folder];}]];
    if(![folder isEqual:_folder])[a addAction:[UIAlertAction actionWithTitle:@"Move to Trash" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x){
        UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"Move notebook to Trash?" message:@"Its files will remain in the hidden Trash folder." preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Move" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *y){
            NSURL *trash=[_root URLByAppendingPathComponent:@".Trash" isDirectory:YES];NSError *error=nil;
            if(![NSFileManager.defaultManager createDirectoryAtURL:trash withIntermediateDirectories:YES attributes:nil error:&error]||![NSFileManager.defaultManager moveItemAtURL:folder toURL:[trash URLByAppendingPathComponent:folder.lastPathComponent] error:&error])[self alert:error.localizedDescription];
        }]];[self presentViewController:confirm animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];
}
- (void)library {
    if(_drawing||![self save])return;
    NSArray *folders=[NSFileManager.defaultManager contentsOfDirectoryAtURL:_root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSMutableArray *records=[NSMutableArray array];
    for(NSURL *folder in folders){
        NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
        NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
        if(![d isKindOfClass:NSDictionary.class])continue;
        NSArray *order=[d[@"order"] isKindOfClass:NSArray.class]?d[@"order"]:nil;NSString *first=order.firstObject;
        NSNumber *cover=first&&[d[@"pdfPages"] isKindOfClass:NSDictionary.class]?d[@"pdfPages"][first]:nil;
        if(!order&&[NSFileManager.defaultManager fileExistsAtPath:[folder URLByAppendingPathComponent:@"source.pdf"].path])cover=@1;
        [records addObject:@{@"url":folder,@"title":[d[@"title"] isKindOfClass:NSString.class]?d[@"title"]:@"Notebook",@"count":d[@"count"]?:@1,@"coverPDF":cover?:@0}];
    }
    [records sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"title"] localizedStandardCompare:b[@"title"]];}];
    UICollectionViewFlowLayout *layout=[UICollectionViewFlowLayout new];
    VNLibrary *library=[[VNLibrary alloc] initWithCollectionViewLayout:layout];library.records=records;
    __weak VNEditor *weak=self;
    library.selected=^(NSURL *folder){[weak openFolder:folder];};
    library.manage=^(NSURL *folder){[weak notebookActions:folder];};
    library.create=^(BOOL imported){if(imported)[weak importPDF];else [weak newNotebook:nil];};
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:library];nav.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];

}
@end
@interface VNApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation VNApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app;(void)options;
    self.window=[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController=[VNEditor new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(VNApp.class));}}
