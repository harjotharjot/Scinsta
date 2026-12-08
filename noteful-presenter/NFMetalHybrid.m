#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <os/lock.h>
#import <simd/simd.h>
#import <math.h>
#import <string.h>

// Experimental scene renderer. No visible composition until an independent
// full-page pixel comparison has passed. All data remains on device.
typedef struct { CGAffineTransform ctm,tm,tlm; CGRect clip; double r,g,b,a,size,tc,tw,tz,leading,rise; int mode,cs; } GState;
@interface NFSceneFont:NSObject
@property(nonatomic) CTFontRef font;
@property(nonatomic,strong) NSData *cidMap;
@property(nonatomic,strong) NSDictionary<NSNumber*,NSNumber*> *widths;
@property(nonatomic) double defaultWidth;
@property(nonatomic) BOOL identity,simple;
@property(nonatomic,strong) NSDictionary<NSNumber*,NSString*> *differences;
@property(nonatomic,strong) NSString *encoding;
@property(nonatomic) NSInteger firstChar;
@property(nonatomic,strong) NSData *cmap;
@property(nonatomic) uint32_t flags;
@end
@implementation NFSceneFont
-(void)dealloc{if(_font)CFRelease(_font);}
@end
@interface NFSceneFill:NSObject
@property(nonatomic) CGPathRef path;
@property(nonatomic) CGRect clip,bounds;
@property(nonatomic) vector_float4 color;
@property(nonatomic) BOOL eo;
@property(nonatomic,strong) id<MTLBuffer> buffer;
@property(nonatomic) NSUInteger vertices;
@end
@implementation NFSceneFill
-(void)dealloc{if(_path)CGPathRelease(_path);}
@end
@interface NFScene:NSObject {
@public GState g; CGMutablePathRef path; BOOL pendingClip,rectOnly,inText;
}
@property(nonatomic,strong) NFSceneFont *font;
@property(nonatomic,strong) id fillSpace;
@property(nonatomic,strong) NSMutableDictionary *spaceCache;
@property(nonatomic,strong) NSMutableDictionary *fonts;
@property(nonatomic,strong) NSMutableArray *stack,*fills;
@property(nonatomic,strong) NSMutableDictionary<NSString*,NSNumber*> *unsupported,*fontInfo;
@property(nonatomic) NSUInteger glyphs,operators,curves;
@property(nonatomic) BOOL bad,limited;
@end
@implementation NFScene
-(instancetype)init{if((self=[super init])){
  path=CGPathCreateMutable();g.ctm=g.tm=g.tlm=CGAffineTransformIdentity;g.clip=CGRectInfinite;g.a=1;g.tz=1;
  _fonts=[NSMutableDictionary dictionary];_spaceCache=[NSMutableDictionary dictionary];_stack=[NSMutableArray array];_fills=[NSMutableArray array];_unsupported=[NSMutableDictionary dictionary];_fontInfo=[NSMutableDictionary dictionary];
}return self;}
-(void)dealloc{CGPathRelease(path);}
@end
static NFScene *S(void*p){return (__bridge NFScene*)p;}
static void note(NFScene*s,NSString*k){s.unsupported[k]=@([s.unsupported[k] unsignedIntegerValue]+1);}
static void count(NSMutableDictionary*d,NSString*k){d[k]=@([d[k] unsignedIntegerValue]+1);}
static BOOL nums(CGPDFScannerRef sc,CGPDFReal*v,unsigned n){for(unsigned i=n;i;i--)if(!CGPDFScannerPopNumber(sc,&v[i-1])||!isfinite(v[i-1]))return NO;return YES;}
static CGPoint tr(NFScene*s,double x,double y){return CGPointApplyAffineTransform(CGPointMake(x,y),s->g.ctm);}
static void move(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[2];if(!nums(sc,v,2)){s.bad=YES;return;}CGPoint q=tr(s,v[0],v[1]);CGPathMoveToPoint(s->path,NULL,q.x,q.y);s->rectOnly=NO;}
static void line(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[2];if(!nums(sc,v,2)){s.bad=YES;return;}CGPoint q=tr(s,v[0],v[1]);CGPathAddLineToPoint(s->path,NULL,q.x,q.y);s->rectOnly=NO;}
static void curve(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[6];if(!nums(sc,v,6)){s.bad=YES;return;}CGPoint a=tr(s,v[0],v[1]),b=tr(s,v[2],v[3]),c=tr(s,v[4],v[5]);CGPathAddCurveToPoint(s->path,NULL,a.x,a.y,b.x,b.y,c.x,c.y);s->rectOnly=NO;s.curves++;}
static void cv(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[4];if(!nums(sc,v,4)){s.bad=YES;return;}CGPoint a=CGPathGetCurrentPoint(s->path),b=tr(s,v[0],v[1]),c=tr(s,v[2],v[3]);CGPathAddCurveToPoint(s->path,NULL,a.x,a.y,b.x,b.y,c.x,c.y);s->rectOnly=NO;s.curves++;}
static void cy(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[4];if(!nums(sc,v,4)){s.bad=YES;return;}CGPoint a=tr(s,v[0],v[1]),b=tr(s,v[2],v[3]);CGPathAddCurveToPoint(s->path,NULL,a.x,a.y,b.x,b.y,b.x,b.y);s->rectOnly=NO;s.curves++;}
static void closeP(CGPDFScannerRef sc,void*p){(void)sc;CGPathCloseSubpath(S(p)->path);}
static void rectP(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[4];if(!nums(sc,v,4)){s.bad=YES;return;}s->rectOnly=CGPathIsEmpty(s->path)&&fabs(s->g.ctm.b)<1e-8&&fabs(s->g.ctm.c)<1e-8;CGRect r=CGRectMake(v[0],v[1],v[2],v[3]);CGPathAddRect(s->path,&s->g.ctm,r);}
static void resetP(NFScene*s){CGPathRelease(s->path);s->path=CGPathCreateMutable();s->pendingClip=NO;s->rectOnly=NO;}
static void addFill(NFScene*s,CGPathRef path,BOOL eo){
  if(CGPathIsEmpty(path))return;
  if(s.fills.count>=4096){s.limited=YES;return;}
  CGRect b=CGPathGetPathBoundingBox(path);
  if(!isfinite(b.origin.x)||!isfinite(b.origin.y)||!isfinite(b.size.width)||!isfinite(b.size.height)||b.size.width<=0||b.size.height<=0)return;
  NFSceneFill*f=[NFSceneFill new];f.path=CGPathCreateCopy(path);f.bounds=b;f.clip=s->g.clip;f.eo=eo;
  f.color=(vector_float4){s->g.r,s->g.g,s->g.b,s->g.a};[s.fills addObject:f];
}
static void finish(NFScene*s,BOOL fill,BOOL eo){
  if(fill)addFill(s,s->path,eo);
  if(s->pendingClip){CGRect r;if(CGPathIsRect(s->path,&r))s->g.clip=CGRectIntersection(s->g.clip,r);else note(s,@"nonrectangular_clip");}
  resetP(s);
}
static void fillP(CGPDFScannerRef sc,void*p){(void)sc;finish(S(p),YES,NO);}
static void fillE(CGPDFScannerRef sc,void*p){(void)sc;finish(S(p),YES,YES);}
static void endP(CGPDFScannerRef sc,void*p){(void)sc;finish(S(p),NO,NO);}
static void strokeP(CGPDFScannerRef sc,void*p){(void)sc;note(S(p),@"stroke");finish(S(p),NO,NO);}
static void bothP(CGPDFScannerRef sc,void*p){(void)sc;note(S(p),@"stroke");finish(S(p),YES,NO);}
static void bothE(CGPDFScannerRef sc,void*p){(void)sc;note(S(p),@"stroke");finish(S(p),YES,YES);}
static void clipP(CGPDFScannerRef sc,void*p){(void)sc;S(p)->pendingClip=YES;}
static void saveG(CGPDFScannerRef sc,void*p){(void)sc;NFScene*s=S(p);if(s.stack.count>=128){s.bad=YES;return;}[s.stack addObject:@[[NSData dataWithBytes:&s->g length:sizeof(GState)],s.font?:NSNull.null,s.fillSpace?:NSNull.null]];}
static void restoreG(CGPDFScannerRef sc,void*p){(void)sc;NFScene*s=S(p);NSArray*a=s.stack.lastObject;if(!a){s.bad=YES;return;}[a[0] getBytes:&s->g length:sizeof(GState)];s.font=a[1]==NSNull.null?nil:a[1];s.fillSpace=a[2]==NSNull.null?nil:a[2];[s.stack removeLastObject];}
static void matrixG(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[6];if(!nums(sc,v,6)){s.bad=YES;return;}s->g.ctm=CGAffineTransformConcat(CGAffineTransformMake(v[0],v[1],v[2],v[3],v[4],v[5]),s->g.ctm);}
static double unit(double x){return fmax(0,fmin(1,x));}
static void gray(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[1];if(!nums(sc,v,1)){s.bad=YES;return;}s->g.r=s->g.g=s->g.b=unit(v[0]);s->g.cs=1;s.fillSpace=nil;}
static void rgb(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[3];if(!nums(sc,v,3)){s.bad=YES;return;}s->g.r=unit(v[0]);s->g.g=unit(v[1]);s->g.b=unit(v[2]);s->g.cs=3;s.fillSpace=nil;}
static void drain(CGPDFScannerRef sc){CGPDFObjectRef o;for(unsigned i=0;i<4096&&CGPDFScannerPopObject(sc,&o);i++){}}
static void ignore(CGPDFScannerRef sc,void*p){(void)p;drain(sc);}
static void unknown(CGPDFScannerRef sc,void*p){note(S(p),@"unsupported_graphics_or_xobject");drain(sc);}
static CGPDFDictionaryRef resource(CGPDFScannerRef sc,const char*category,const char*name){
  CGPDFObjectRef o=CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(sc),category,name);
  CGPDFDictionaryRef d=NULL;if(o)CGPDFObjectGetValue(o,kCGPDFObjectTypeDictionary,&d);return d;
}
static BOOL arrayNumbers(CGPDFDictionaryRef d,const char*k,CGFloat*out,size_t n){
  CGPDFArrayRef a=NULL;if(!CGPDFDictionaryGetArray(d,k,&a)||CGPDFArrayGetCount(a)!=n)return NO;
  for(size_t i=0;i<n;i++){CGPDFReal v;if(!CGPDFArrayGetNumber(a,i,&v)||!isfinite(v))return NO;out[i]=v;}return YES;
}
static NSString *colorDescription(CGPDFObjectRef o){
  if(!o)return @"missing_resource";const char*n=NULL;CGPDFArrayRef a=NULL;
  if(CGPDFObjectGetValue(o,kCGPDFObjectTypeName,&n))return [NSString stringWithUTF8String:n];
  if(CGPDFObjectGetValue(o,kCGPDFObjectTypeArray,&a)&&CGPDFArrayGetName(a,0,&n)){
    if(!strcmp(n,"ICCBased")){
      CGPDFStreamRef st=NULL;CGPDFInteger components=0;
      if(CGPDFArrayGetStream(a,1,&st))CGPDFDictionaryGetInteger(CGPDFStreamGetDictionary(st),"N",&components);
      return [NSString stringWithFormat:@"ICCBased/%ld",(long)components];
    }
    return [NSString stringWithUTF8String:n];
  }return [NSString stringWithFormat:@"object_type_%d",(int)CGPDFObjectGetType(o)];
}
static CGColorSpaceRef colorSpaceObjectDepth(CGPDFObjectRef o,unsigned depth){
  const char*name=NULL;if(!o||depth>4)return NULL;
  if(CGPDFObjectGetValue(o,kCGPDFObjectTypeName,&name)){
    if(!strcmp(name,"DeviceRGB"))return CGColorSpaceCreateDeviceRGB();
    if(!strcmp(name,"DeviceGray"))return CGColorSpaceCreateDeviceGray();
    if(!strcmp(name,"DeviceCMYK"))return CGColorSpaceCreateDeviceCMYK();
    return NULL;
  }
  CGPDFArrayRef a=NULL;if(!CGPDFObjectGetValue(o,kCGPDFObjectTypeArray,&a)||!CGPDFArrayGetName(a,0,&name))return NULL;
  if(!strcmp(name,"ICCBased")){
    CGPDFStreamRef stream=NULL;if(!CGPDFArrayGetStream(a,1,&stream))return NULL;
    CGPDFDataFormat format;CFDataRef data=CGPDFStreamCopyData(stream,&format);
    CGColorSpaceRef space=data?CGColorSpaceCreateWithICCData(data):NULL;if(data)CFRelease(data);
    if(space)return space;
    // PDF specifies Alternate when the embedded profile is unusable.
    CGPDFDictionaryRef d=CGPDFStreamGetDictionary(stream);CGPDFObjectRef alt=NULL;
    if(CGPDFDictionaryGetObject(d,"Alternate",&alt))return colorSpaceObjectDepth(alt,depth+1);
    CGPDFInteger n=0;if(CGPDFDictionaryGetInteger(d,"N",&n)){
      if(n==1)return CGColorSpaceCreateDeviceGray();if(n==3)return CGColorSpaceCreateDeviceRGB();if(n==4)return CGColorSpaceCreateDeviceCMYK();
    }return NULL;
  }
  if(!strcmp(name,"CalGray")||!strcmp(name,"CalRGB")||!strcmp(name,"Lab")){
    CGPDFDictionaryRef d=NULL;if(!CGPDFArrayGetDictionary(a,1,&d))return NULL;
    CGFloat white[3],black[3]={0,0,0};
    if(!arrayNumbers(d,"WhitePoint",white,3)||white[0]<=0||white[1]<=0||white[2]<=0)return NULL;
    arrayNumbers(d,"BlackPoint",black,3);
    if(!strcmp(name,"CalGray")){CGPDFReal gamma=1;CGPDFDictionaryGetNumber(d,"Gamma",&gamma);return gamma>0?CGColorSpaceCreateCalibratedGray(white,black,gamma):NULL;}
    if(!strcmp(name,"CalRGB")){
      CGFloat gamma[3]={1,1,1},matrix[9]={1,0,0,0,1,0,0,0,1};
      arrayNumbers(d,"Gamma",gamma,3);arrayNumbers(d,"Matrix",matrix,9);
      return CGColorSpaceCreateCalibratedRGB(white,black,gamma,matrix);
    }
    CGFloat range[4]={-100,100,-100,100};arrayNumbers(d,"Range",range,4);
    return CGColorSpaceCreateLab(white,black,range);
  }
  if(!strcmp(name,"Indexed")||!strcmp(name,"I")){
    CGPDFObjectRef base=NULL;CGPDFInteger high=0;if(!CGPDFArrayGetObject(a,1,&base)||!CGPDFArrayGetInteger(a,2,&high)||high<0||high>255)return NULL;
    CGColorSpaceRef b=colorSpaceObjectDepth(base,depth+1);if(!b)return NULL;
    size_t needed=(high+1)*CGColorSpaceGetNumberOfComponents(b);const unsigned char*bytes=NULL;size_t len=0;CFDataRef data=NULL;
    CGPDFStringRef str=NULL;CGPDFStreamRef stream=NULL;
    if(CGPDFArrayGetString(a,3,&str)){bytes=CGPDFStringGetBytePtr(str);len=CGPDFStringGetLength(str);}
    else if(CGPDFArrayGetStream(a,3,&stream)){CGPDFDataFormat format;data=CGPDFStreamCopyData(stream,&format);if(data){bytes=CFDataGetBytePtr(data);len=CFDataGetLength(data);}}
    CGColorSpaceRef result=bytes&&len>=needed?CGColorSpaceCreateIndexed(b,(size_t)high,bytes):NULL;
    if(data)CFRelease(data);CGColorSpaceRelease(b);return result;
  }
  return NULL;
}
static CGColorSpaceRef colorSpaceObject(CGPDFObjectRef o){return colorSpaceObjectDepth(o,0);}
static CGColorSpaceRef deviceSpace(int n){return n==1?CGColorSpaceCreateDeviceGray():n==3?CGColorSpaceCreateDeviceRGB():n==4?CGColorSpaceCreateDeviceCMYK():NULL;}
static void setColor(NFScene*s,CGColorSpaceRef space,const CGPDFReal*v,unsigned n){
  if(!space||CGColorSpaceGetNumberOfComponents(space)!=n||n>4){note(s,@"color_space_invalid");return;}
  CGFloat components[5]={0,0,0,0,1};for(unsigned i=0;i<n;i++)components[i]=v[i];components[n]=1;
  CGColorRef c=CGColorCreate(space,components);CGColorSpaceRef target=CGColorSpaceCreateDeviceRGB();
  CGColorRef rgb=c?CGColorCreateCopyByMatchingToColorSpace(target,kCGRenderingIntentDefault,c,NULL):NULL;
  if(rgb&&CGColorGetNumberOfComponents(rgb)==4){const CGFloat*x=CGColorGetComponents(rgb);s->g.r=unit(x[0]);s->g.g=unit(x[1]);s->g.b=unit(x[2]);}
  else note(s,@"color_conversion_failed");
  if(c)CGColorRelease(c);if(rgb)CGColorRelease(rgb);CGColorSpaceRelease(target);
}
static void cs(CGPDFScannerRef sc,void*p){
  NFScene*s=S(p);const char*n=NULL;if(!CGPDFScannerPopName(sc,&n)){s.bad=YES;return;}
  CGColorSpaceRef space=NULL;
  if(!strcmp(n,"DeviceRGB"))space=deviceSpace(3);
  else if(!strcmp(n,"DeviceGray"))space=deviceSpace(1);
  else if(!strcmp(n,"DeviceCMYK"))space=deviceSpace(4);
  else {CGPDFObjectRef o=CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(sc),"ColorSpace",n);
    NSValue*k=[NSValue valueWithPointer:o];id cached=s.spaceCache[k];
    if(cached)space=(CGColorSpaceRef)CFRetain((__bridge CFTypeRef)cached);
    else{space=colorSpaceObject(o);count(s.fontInfo,[NSString stringWithFormat:@"colorspace %s / %@",n,colorDescription(o)]);if(space)s.spaceCache[k]=(__bridge id)space;}}
  if(!space){s->g.cs=-1;s.fillSpace=nil;note(s,[NSString stringWithFormat:@"color_space_unsupported:%s",n]);return;}
  s->g.cs=(int)CGColorSpaceGetNumberOfComponents(space);s.fillSpace=CFBridgingRelease(space);
  CGPDFReal v[4]={0,0,0,1};setColor(s,(__bridge CGColorSpaceRef)s.fillSpace,v,(unsigned)s->g.cs);
}
static void scn(CGPDFScannerRef sc,void*p){
  NFScene*s=S(p);int n=s->g.cs?s->g.cs:1;CGPDFReal v[4];
  if(n<1||n>4||!nums(sc,v,n)){note(s,@"fill_components_unsupported");drain(sc);return;}
  CGColorSpaceRef space=s.fillSpace?(__bridge CGColorSpaceRef)s.fillSpace:deviceSpace(n);
  setColor(s,space,v,n);if(!s.fillSpace&&space)CGColorSpaceRelease(space);
}
static void cmyk(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[4];if(!nums(sc,v,4)){s.bad=YES;return;}CGColorSpaceRef space=deviceSpace(4);setColor(s,space,v,4);CGColorSpaceRelease(space);s->g.cs=4;s.fillSpace=nil;}
static void gs(CGPDFScannerRef sc,void*p){
  NFScene*s=S(p);const char*n=NULL;if(!CGPDFScannerPopName(sc,&n)){s.bad=YES;return;}
  CGPDFDictionaryRef d=resource(sc,"ExtGState",n);if(!d){note(s,@"missing_extgstate");return;}
  CGPDFReal a;if(CGPDFDictionaryGetNumber(d,"ca",&a))s->g.a=unit(a);
  const char*blend=NULL;CGPDFObjectRef obj=NULL;
  if(CGPDFDictionaryGetName(d,"BM",&blend)){if(strcmp(blend,"Normal")&&strcmp(blend,"Compatible"))note(s,@"non_normal_blend");}
  else if(CGPDFDictionaryGetObject(d,"BM",&obj))note(s,@"blend_array");
  const char*mask=NULL;if(CGPDFDictionaryGetObject(d,"SMask",&obj)&&(!CGPDFDictionaryGetName(d,"SMask",&mask)||strcmp(mask,"None")))note(s,@"soft_mask");
}
static NSString *dictName(CGPDFDictionaryRef d,const char*k){const char*n=NULL;return d&&CGPDFDictionaryGetName(d,k,&n)?[NSString stringWithUTF8String:n]:@"missing";}
static NSData *streamBytes(CGPDFDictionaryRef d,const char*k){
  CGPDFStreamRef st=NULL;if(!d||!CGPDFDictionaryGetStream(d,k,&st))return nil;
  CGPDFDataFormat format;CFDataRef data=CGPDFStreamCopyData(st,&format);return CFBridgingRelease(data);
}
static NFSceneFont *loadFont(NFScene*s,CGPDFDictionaryRef d){
  if(!d){note(s,@"font_resource_missing");return nil;}
  NSString*type=dictName(d,"Subtype"),*enc=dictName(d,"Encoding");
  count(s.fontInfo,[NSString stringWithFormat:@"%@ / %@",type,enc]);
  if([type isEqualToString:@"TrueType"]){
    CGPDFDictionaryRef descriptor=NULL,encoding=NULL;CGPDFDictionaryGetDictionary(d,"FontDescriptor",&descriptor);
    NSData*bytes=streamBytes(descriptor,"FontFile2");if(!bytes.length||bytes.length>16*1024*1024){note(s,@"simple_font_program_missing");return nil;}
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);CGFontRef cg=provider?CGFontCreateWithDataProvider(provider):NULL;if(provider)CGDataProviderRelease(provider);
    if(!cg){note(s,@"simple_font_program_invalid");return nil;}
    CTFontRef ct=CTFontCreateWithGraphicsFont(cg,1,NULL,NULL);CGFontRelease(cg);if(!ct){note(s,@"simple_font_coretext_failed");return nil;}
    NFSceneFont*f=[NFSceneFont new];f.font=ct;f.simple=YES;
    f.cmap=CFBridgingRelease(CTFontCopyTable(ct,kCTFontTableCmap,kCTFontTableOptionNoOptions));
    CGPDFInteger flags=0;if(descriptor)CGPDFDictionaryGetInteger(descriptor,"Flags",&flags);f.flags=(uint32_t)flags;
    NSMutableDictionary*diff=[NSMutableDictionary dictionary];
    if(CGPDFDictionaryGetDictionary(d,"Encoding",&encoding)){
      enc=dictName(encoding,"BaseEncoding");
      CGPDFArrayRef a=NULL;if(CGPDFDictionaryGetArray(encoding,"Differences",&a)){
        CGPDFInteger code=-1;
        for(size_t i=0;i<CGPDFArrayGetCount(a);i++){const char*n=NULL;CGPDFInteger x;
          if(CGPDFArrayGetInteger(a,i,&x))code=x;
          else if(CGPDFArrayGetName(a,i,&n)&&code>=0&&code<=255){diff[@(code++)]=[NSString stringWithUTF8String:n];}
          else note(s,@"simple_font_differences_invalid");
        }
      }
    }
    f.encoding=enc;f.differences=diff;
    count(s.fontInfo,[NSString stringWithFormat:@"simple font %@ / flags %u / cmap bytes %lu / differences %lu / glyph count %lu",enc,f.flags,(unsigned long)f.cmap.length,(unsigned long)diff.count,(unsigned long)CTFontGetGlyphCount(ct)]);
    CGPDFInteger first=0;CGPDFDictionaryGetInteger(d,"FirstChar",&first);f.firstChar=first;
    CGPDFReal missing=0;if(descriptor)CGPDFDictionaryGetNumber(descriptor,"MissingWidth",&missing);f.defaultWidth=missing;
    CGPDFArrayRef widths=NULL;NSMutableDictionary*w=[NSMutableDictionary dictionary];
    if(CGPDFDictionaryGetArray(d,"Widths",&widths))for(size_t i=0;i<CGPDFArrayGetCount(widths)&&i<256;i++){CGPDFReal v;if(CGPDFArrayGetNumber(widths,i,&v))w[@(first+i)]=@(v);}
    f.widths=w;return f;
  }
  if(![type isEqualToString:@"Type0"]||![enc isEqualToString:@"Identity-H"]){note(s,@"font_encoding_unsupported");return nil;}
  CGPDFArrayRef descendants=NULL;CGPDFDictionaryRef cid=NULL,descriptor=NULL;
  if(!CGPDFDictionaryGetArray(d,"DescendantFonts",&descendants)||!CGPDFArrayGetDictionary(descendants,0,&cid)){note(s,@"font_descendant_missing");return nil;}
  NSString*sub=dictName(cid,"Subtype");count(s.fontInfo,sub);
  if(![sub isEqualToString:@"CIDFontType2"]){note(s,@"font_cid_subtype_unsupported");return nil;}
  if(!CGPDFDictionaryGetDictionary(cid,"FontDescriptor",&descriptor)){note(s,@"font_descriptor_missing");return nil;}
  NSData*bytes=streamBytes(descriptor,"FontFile2");
  if(!bytes.length||bytes.length>16*1024*1024){note(s,@"font_program_missing");return nil;}
  CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
  CGFontRef font=provider?CGFontCreateWithDataProvider(provider):NULL;if(provider)CGDataProviderRelease(provider);
  if(!font){note(s,@"font_program_invalid");return nil;}
  CTFontRef ct=CTFontCreateWithGraphicsFont(font,1,NULL,NULL);CGFontRelease(font);
  if(!ct){note(s,@"font_coretext_failed");return nil;}
  NFSceneFont*f=[NFSceneFont new];f.font=ct;
  NSString*map=dictName(cid,"CIDToGIDMap");f.cidMap=streamBytes(cid,"CIDToGIDMap");f.identity=[map isEqualToString:@"Identity"]||(!f.cidMap&&[map isEqualToString:@"missing"]);
  if(!f.identity&&!f.cidMap){note(s,@"cid_map_unsupported");return nil;}
  CGPDFReal dw=1000;CGPDFDictionaryGetNumber(cid,"DW",&dw);f.defaultWidth=dw;
  NSMutableDictionary*w=[NSMutableDictionary dictionary];CGPDFArrayRef a=NULL;
  if(CGPDFDictionaryGetArray(cid,"W",&a)){
    size_t n=CGPDFArrayGetCount(a);
    for(size_t i=0;i<n;){
      CGPDFInteger first=0;if(!CGPDFArrayGetInteger(a,i++,&first)||i>=n||first<0||first>65535){note(s,@"bad_widths");break;}
      CGPDFArrayRef vals=NULL;
      if(CGPDFArrayGetArray(a,i,&vals)){i++;size_t k=CGPDFArrayGetCount(vals);for(size_t j=0;j<k&&first+(long)j<=65535;j++){CGPDFReal x;if(CGPDFArrayGetNumber(vals,j,&x))w[@(first+j)]=@(x);}}
      else{CGPDFInteger last;CGPDFReal x;if(!CGPDFArrayGetInteger(a,i++,&last)||i>=n||!CGPDFArrayGetNumber(a,i++,&x)||last<first||last>65535){note(s,@"bad_widths");break;}for(long j=first;j<=last;j++)w[@(j)]=@(x);}
    }
  }
  f.widths=w;return f;
}
static void tf(CGPDFScannerRef sc,void*p){
  NFScene*s=S(p);CGPDFReal size;const char*n=NULL;if(!CGPDFScannerPopNumber(sc,&size)||!CGPDFScannerPopName(sc,&n)||!isfinite(size)){s.bad=YES;return;}
  s->g.size=size;CGPDFDictionaryRef d=resource(sc,"Font",n);NSValue*k=[NSValue valueWithPointer:d];id f=s.fonts[k];
  if(!f){f=loadFont(s,d)?:NSNull.null;s.fonts[k]=f;}s.font=f==NSNull.null?nil:f;
}
static void bt(CGPDFScannerRef sc,void*p){(void)sc;NFScene*s=S(p);s->inText=YES;s->g.tm=s->g.tlm=CGAffineTransformIdentity;}
static void et(CGPDFScannerRef sc,void*p){(void)sc;S(p)->inText=NO;}
static void tm(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFReal v[6];if(!nums(sc,v,6)){s.bad=YES;return;}s->g.tm=s->g.tlm=CGAffineTransformMake(v[0],v[1],v[2],v[3],v[4],v[5]);}
static void shift(NFScene*s,double x,double y){s->g.tlm=CGAffineTransformConcat(CGAffineTransformMakeTranslation(x,y),s->g.tlm);s->g.tm=s->g.tlm;}
static void td(CGPDFScannerRef sc,void*p){CGPDFReal v[2];NFScene*s=S(p);if(!nums(sc,v,2)){s.bad=YES;return;}shift(s,v[0],v[1]);}
static void tD(CGPDFScannerRef sc,void*p){CGPDFReal v[2];NFScene*s=S(p);if(!nums(sc,v,2)){s.bad=YES;return;}s->g.leading=-v[1];shift(s,v[0],v[1]);}
static void tstar(CGPDFScannerRef sc,void*p){(void)sc;NFScene*s=S(p);shift(s,0,-s->g.leading);}
#define VAL(fn,field,scale) static void fn(CGPDFScannerRef sc,void*p){CGPDFReal v;NFScene*s=S(p);if(!nums(sc,&v,1)){s.bad=YES;return;}s->g.field=v*(scale);}
VAL(tc,tc,1) VAL(tw,tw,1) VAL(tz,tz,.01) VAL(tl,leading,1) VAL(ts,rise,1) VAL(trMode,mode,1)
#undef VAL
static void advance(NFScene*s,double dx){s->g.tm=CGAffineTransformConcat(CGAffineTransformMakeTranslation(dx,0),s->g.tm);}
static uint16_t u16(const uint8_t*p){return (uint16_t)((p[0]<<8)|p[1]);}
static uint32_t u32(const uint8_t*p){return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];}
static uint16_t lookupCmap(const uint8_t*p,size_t n,uint32_t code){
  if(n<4)return 0;uint16_t format=u16(p);
  if(format==0){return n>=262&&u16(p+2)>=262&&code<256?p[6+code]:0;}
  if(format==6){if(n<10)return 0;size_t len=u16(p+2),first=u16(p+6),count=u16(p+8);
    if(len>n||len<10||count>(len-10)/2||code<first||code-first>=count)return 0;return u16(p+10+2*(code-first));}
  if(format==4){
    if(n<16||code>65535)return 0;size_t len=u16(p+2),seg=u16(p+6)/2;
    if(len>n||len<16||!seg||seg>(len-16)/8)return 0;
    size_t ends=14,starts=16+2*seg,deltas=starts+2*seg,ranges=deltas+2*seg;
    for(size_t i=0;i<seg;i++){uint16_t end=u16(p+ends+2*i),start=u16(p+starts+2*i);
      if(code>end)continue;if(code<start)return 0;uint16_t delta=u16(p+deltas+2*i),range=u16(p+ranges+2*i);
      if(!range)return (uint16_t)(code+delta);
      size_t offset=ranges+2*i+range+2*(code-start);if(offset+2>len)return 0;
      uint16_t g=u16(p+offset);return g?(uint16_t)(g+delta):0;
    }return 0;
  }
  if(format==12||format==13){
    if(n<16)return 0;uint32_t len=u32(p+4),count=u32(p+12);if(len>n||len<16||count>(len-16)/12)return 0;
    uint32_t lo=0,hi=count;
    while(lo<hi){uint32_t mid=lo+(hi-lo)/2;const uint8_t*g=p+16+12*(size_t)mid;uint32_t first=u32(g),last=u32(g+4);
      if(code<first)hi=mid;else if(code>last)lo=mid+1;else{uint64_t id=(uint64_t)u32(g+8)+(format==12?code-first:0);return id<=65535?(uint16_t)id:0;}}
  }return 0;
}
static CGGlyph rawCmap(NFSceneFont*f,unsigned code,int platform,int encoding){
  const uint8_t*p=f.cmap.bytes;size_t n=f.cmap.length;if(n<4)return 0;unsigned count=u16(p+2);if(count>(n-4)/8)return 0;
  for(unsigned i=0;i<count;i++){const uint8_t*r=p+4+i*8;unsigned plat=u16(r),enc=u16(r+2);uint32_t off=u32(r+4);
    if((int)plat!=platform||(encoding>=0&&(int)enc!=encoding)||off>=n)continue;
    CGGlyph g=lookupCmap(p+off,n-off,code);if(g&&g<CTFontGetGlyphCount(f.font))return g;
  }return 0;
}
static CGGlyph unicodeGlyph(NFSceneFont*f,UniChar c){
  CGGlyph g=0;if(CTFontGetGlyphsForCharacters(f.font,&c,&g,1)&&g)return g;
  g=rawCmap(f,c,0,-1);if(!g)g=rawCmap(f,c,3,1);if(!g)g=rawCmap(f,c,3,10);return g;
}
static CGGlyph simpleGlyph(NFSceneFont*f,unsigned code){
  NSString*name=f.differences[@(code)];CGGlyph g=0;
  if(name){
    CGFontRef cg=CTFontCopyGraphicsFont(f.font,NULL);if(cg){g=CGFontGetGlyphWithGlyphName(cg,(__bridge CFStringRef)name);CGFontRelease(cg);}
    if(g)return g;
    if(name.length==1){g=unicodeGlyph(f,[name characterAtIndex:0]);if(g)return g;}
    if([name hasPrefix:@"uni"]&&name.length==7){unsigned v=0;NSScanner*scan=[NSScanner scannerWithString:[name substringFromIndex:3]];if([scan scanHexInt:&v]&&scan.isAtEnd&&v<=65535){g=unicodeGlyph(f,v);if(g)return g;}}
  }
  BOOL mac=[f.encoding isEqualToString:@"MacRomanEncoding"],symbolic=(f.flags&4)!=0;
  // PDF simple TrueType fonts often carry only a Macintosh byte-code cmap
  // or a Microsoft symbolic cmap (F000+code). Query those directly rather
  // than assuming CoreText exposes a Unicode mapping.
  if(mac&&!name){g=rawCmap(f,code,1,0);if(g)return g;}
  if(symbolic||[f.encoding isEqualToString:@"missing"]){
    g=rawCmap(f,code,3,0);if(!g)g=rawCmap(f,0xF000+code,3,0);
    if(!g)g=rawCmap(f,0xF100+code,3,0);if(!g)g=rawCmap(f,0xF200+code,3,0);
    if(!g)g=rawCmap(f,code,1,0);if(g)return g;
  }
  NSStringEncoding enc=[f.encoding isEqualToString:@"WinAnsiEncoding"]?NSWindowsCP1252StringEncoding:NSMacOSRomanStringEncoding;
  unsigned char ch=(unsigned char)code;NSString*unicode=[[NSString alloc]initWithBytes:&ch length:1 encoding:enc];
  if(unicode.length==1){g=unicodeGlyph(f,[unicode characterAtIndex:0]);if(g)return g;}
  // Some subset fonts use a private Unicode encoding.
  g=unicodeGlyph(f,0xF000+code);if(g)return g;
  if([f.encoding isEqualToString:@"missing"]&&code<CTFontGetGlyphCount(f.font))return (CGGlyph)code;
  return 0;
}
static void show(NFScene*s,CGPDFStringRef str){
  if(!s.font){note(s,@"text_without_supported_font");return;}
  if(s->g.mode!=0&&s->g.mode!=3){note(s,@"text_render_mode");return;}
  const unsigned char*b=CGPDFStringGetBytePtr(str);size_t n=CGPDFStringGetLength(str);
  unsigned step=s.font.simple?1:2;
  if(n%step){note(s,@"odd_cid_string");return;}
  if(n>65536||s.glyphs+n/step>20000){s.limited=YES;return;}
  for(size_t i=0;i<n;i+=step){
    unsigned cid=step==1?b[i]:(b[i]<<8)|b[i+1],gid=cid;
    if(s.font.simple){
      // Invisible text must advance the text matrix but does not require a
      // visible glyph outline.
      gid=s->g.mode==3?0:simpleGlyph(s.font,cid);
      if(s->g.mode==0&&!gid&&cid!=0)note(s,@"simple_glyph_missing");
    }else if(!s.font.identity){const unsigned char*m=s.font.cidMap.bytes;if(cid*2+1>=s.font.cidMap.length){note(s,@"cid_map_range");continue;}gid=(m[cid*2]<<8)|m[cid*2+1];}
    if(s->g.mode==0&&gid>=CTFontGetGlyphCount(s.font.font)){note(s,@"glyph_range");continue;}
    double w=s.font.widths[@(cid)]?s.font.widths[@(cid)].doubleValue:s.font.defaultWidth;
    if(s->g.mode==0){
      CGAffineTransform t=CGAffineTransformMake(s->g.size*s->g.tz,0,0,s->g.size,0,s->g.rise);
      t=CGAffineTransformConcat(CGAffineTransformConcat(t,s->g.tm),s->g.ctm);
      CGPathRef glyph=CTFontCreatePathForGlyph(s.font.font,(CGGlyph)gid,&t);
      if(glyph){addFill(s,glyph,NO);CGPathRelease(glyph);}else if(gid!=0&&w!=0&&cid!=32)note(s,@"empty_glyph_outline");
    }
    advance(s,(w/1000*s->g.size+s->g.tc+(s.font.simple&&cid==32?s->g.tw:0))*s->g.tz);s.glyphs++;
  }
}
static void tj(CGPDFScannerRef sc,void*p){CGPDFStringRef str=NULL;if(CGPDFScannerPopString(sc,&str))show(S(p),str);else S(p).bad=YES;}
static void tJ(CGPDFScannerRef sc,void*p){CGPDFArrayRef a=NULL;NFScene*s=S(p);if(!CGPDFScannerPopArray(sc,&a)){s.bad=YES;return;}for(size_t i=0;i<CGPDFArrayGetCount(a);i++){CGPDFStringRef str;CGPDFReal v;if(CGPDFArrayGetString(a,i,&str))show(s,str);else if(CGPDFArrayGetNumber(a,i,&v))advance(s,-v/1000*s->g.size*s->g.tz);else note(s,@"bad_TJ");}}
static void quote(CGPDFScannerRef sc,void*p){tstar(sc,p);tj(sc,p);}
static void dquote(CGPDFScannerRef sc,void*p){NFScene*s=S(p);CGPDFStringRef str;CGPDFReal c,w;if(!CGPDFScannerPopString(sc,&str)||!CGPDFScannerPopNumber(sc,&c)||!CGPDFScannerPopNumber(sc,&w)){s.bad=YES;return;}s->g.tc=c;s->g.tw=w;tstar(sc,p);show(s,str);}
static void scan(CGPDFPageRef page,NFScene*s){
  CGPDFOperatorTableRef t=CGPDFOperatorTableCreate();
#define OP(n,f) CGPDFOperatorTableSetCallback(t,n,f)
  OP("m",move);OP("l",line);OP("c",curve);OP("v",cv);OP("y",cy);OP("h",closeP);OP("re",rectP);
  OP("f",fillP);OP("F",fillP);OP("f*",fillE);OP("n",endP);OP("S",strokeP);OP("s",strokeP);OP("B",bothP);OP("b",bothP);OP("B*",bothE);OP("b*",bothE);
  OP("W",clipP);OP("W*",clipP);OP("q",saveG);OP("Q",restoreG);OP("cm",matrixG);OP("g",gray);OP("rg",rgb);OP("gs",gs);OP("cs",cs);OP("sc",scn);OP("scn",scn);OP("k",cmyk);
  OP("BT",bt);OP("ET",et);OP("Tf",tf);OP("Tm",tm);OP("Td",td);OP("TD",tD);OP("T*",tstar);OP("Tj",tj);OP("TJ",tJ);OP("'",quote);OP("\"",dquote);
  OP("Tc",tc);OP("Tw",tw);OP("Tz",tz);OP("TL",tl);OP("Ts",ts);OP("Tr",trMode);
  const char*unsupported[]={"Do","BI","ID","EI","sh"};
  for(unsigned i=0;i<sizeof(unsupported)/sizeof(*unsupported);i++)OP(unsupported[i],unknown);
  const char*ignored[]={"G","RG","K","CS","SC","SCN","w","J","j","M","d","ri","i","MP","DP","BMC","BDC","EMC","BX","EX"};
  for(unsigned i=0;i<sizeof(ignored)/sizeof(*ignored);i++)OP(ignored[i],ignore);
#undef OP
  CGPDFContentStreamRef stream=CGPDFContentStreamCreateWithPage(page);
  CGPDFScannerRef scanner=stream?CGPDFScannerCreate(stream,t,(__bridge void*)s):NULL;
  if(!scanner||!CGPDFScannerScan(scanner))s.bad=YES;
  if(scanner)CGPDFScannerRelease(scanner);if(stream)CGPDFContentStreamRelease(stream);CGPDFOperatorTableRelease(t);
}

// Winding triangles, model-space vertices. Subdivision tolerance is specified
// in page points based on the maximum tested pixel scale.
typedef struct {__unsafe_unretained NSMutableData* data;CGPoint a,last;double tol;BOOL open,bad;} Mesh;
static void edge(Mesh*m,CGPoint p){if(m->data.length>=8*300000){m->bad=YES;return;}vector_float2 v[3]={{m->a.x,m->a.y},{m->last.x,m->last.y},{p.x,p.y}};[m->data appendBytes:v length:sizeof(v)];m->last=p;}
static CGPoint mid(CGPoint a,CGPoint b){return CGPointMake((a.x+b.x)*.5,(a.y+b.y)*.5);}
static double dist(CGPoint p,CGPoint a,CGPoint b){double x=b.x-a.x,y=b.y-a.y,l=x*x+y*y;if(l<1e-24)return hypot(p.x-a.x,p.y-a.y);double t=fmax(0,fmin(1,((p.x-a.x)*x+(p.y-a.y)*y)/l));return hypot(p.x-a.x-t*x,p.y-a.y-t*y);}
static void cubic(Mesh*m,CGPoint a,CGPoint b,CGPoint c,CGPoint d,int depth){if(m->bad)return;if(depth>=16||fmax(dist(b,a,d),dist(c,a,d))<=m->tol){edge(m,d);return;}CGPoint ab=mid(a,b),bc=mid(b,c),cd=mid(c,d),abc=mid(ab,bc),bcd=mid(bc,cd),z=mid(abc,bcd);cubic(m,a,ab,abc,z,depth+1);cubic(m,z,bcd,cd,d,depth+1);}
static void closeM(Mesh*m){if(m->open){edge(m,m->a);m->open=NO;}}
static void elem(void*p,const CGPathElement*e){Mesh*m=p;if(m->bad)return;const CGPoint*q=e->points;switch(e->type){
case kCGPathElementMoveToPoint:closeM(m);m->a=m->last=q[0];m->open=YES;break;
case kCGPathElementAddLineToPoint:edge(m,q[0]);break;
case kCGPathElementAddQuadCurveToPoint:{CGPoint a=m->last,b=CGPointMake(a.x+(q[0].x-a.x)*2/3,a.y+(q[0].y-a.y)*2/3),c=CGPointMake(q[1].x+(q[0].x-q[1].x)*2/3,q[1].y+(q[0].y-q[1].y)*2/3);cubic(m,a,b,c,q[1],0);break;}
case kCGPathElementAddCurveToPoint:cubic(m,m->last,q[0],q[1],q[2],0);break;
case kCGPathElementCloseSubpath:closeM(m);break;}}
static MTLStencilDescriptor* sd(MTLCompareFunction cmp,MTLStencilOperation op){MTLStencilDescriptor*d=[MTLStencilDescriptor new];d.stencilCompareFunction=cmp;d.stencilFailureOperation=MTLStencilOperationKeep;d.depthFailureOperation=MTLStencilOperationKeep;d.depthStencilPassOperation=op;d.readMask=255;d.writeMask=255;return d;}
static id<MTLDepthStencilState> ds(id<MTLDevice>d,MTLStencilDescriptor*f,MTLStencilDescriptor*b){MTLDepthStencilDescriptor*s=[MTLDepthStencilDescriptor new];s.frontFaceStencil=f;s.backFaceStencil=b;return[d newDepthStencilStateWithDescriptor:s];}
@interface NFSceneGPU:NSObject
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) id<MTLRenderPipelineState> winding,paint;
@property(nonatomic,strong) id<MTLDepthStencilState> nonzero,parity,resolve;
@property(nonatomic) NSUInteger samples;
@end
@implementation NFSceneGPU
@end
static NFSceneGPU*gpu(NSMutableString*r){
  NFSceneGPU*g=[NFSceneGPU new];g.device=MTLCreateSystemDefaultDevice();if(!g.device)return nil;g.queue=[g.device newCommandQueue];g.samples=[g.device supportsTextureSampleCount:8]?8:[g.device supportsTextureSampleCount:4]?4:1;
  [r appendFormat:@"selected_msaa=%lu\n",(unsigned long)g.samples];
  NSString*source=@"#include <metal_stdlib>\nusing namespace metal;\nstruct Out {float4 position [[position]];}; vertex Out v(uint i [[vertex_id]],const device float2*p [[buffer(0)]],constant float4&t [[buffer(1)]]){Out o;o.position=float4(p[i]*t.xy+t.zw,0,1);return o;}\nfragment float4 f(constant float4&c [[buffer(0)]]){return float4(c.rgb*c.a,c.a);}";
  NSError*err=nil;id<MTLLibrary>lib=[g.device newLibraryWithSource:source options:nil error:&err];if(!lib){[r appendFormat:@"scene_shader_error=%@\n",err.localizedDescription];return nil;}
  MTLRenderPipelineDescriptor*d=[MTLRenderPipelineDescriptor new];d.vertexFunction=[lib newFunctionWithName:@"v"];d.fragmentFunction=[lib newFunctionWithName:@"f"];d.rasterSampleCount=g.samples;d.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;d.colorAttachments[0].writeMask=MTLColorWriteMaskNone;
  g.winding=[g.device newRenderPipelineStateWithDescriptor:d error:&err];
  d.colorAttachments[0].writeMask=MTLColorWriteMaskAll;d.colorAttachments[0].blendingEnabled=YES;d.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorOne;d.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;d.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;d.colorAttachments[0].destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
  g.paint=[g.device newRenderPipelineStateWithDescriptor:d error:&err];
  g.nonzero=ds(g.device,sd(MTLCompareFunctionAlways,MTLStencilOperationIncrementWrap),sd(MTLCompareFunctionAlways,MTLStencilOperationDecrementWrap));g.parity=ds(g.device,sd(MTLCompareFunctionAlways,MTLStencilOperationInvert),sd(MTLCompareFunctionAlways,MTLStencilOperationInvert));g.resolve=ds(g.device,sd(MTLCompareFunctionNotEqual,MTLStencilOperationZero),sd(MTLCompareFunctionNotEqual,MTLStencilOperationZero));
  if(!g.winding||!g.paint||!g.nonzero||!g.parity||!g.resolve){[r appendFormat:@"scene_pipeline_error=%@\n",err.localizedDescription];return nil;}return g;
}
static id<MTLTexture> tex(NFSceneGPU*g,MTLPixelFormat f,NSUInteger w,NSUInteger h,NSUInteger n,MTLStorageMode storage){
  MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];d.textureType=n>1?MTLTextureType2DMultisample:MTLTextureType2D;d.sampleCount=n;d.storageMode=storage;d.usage=MTLTextureUsageRenderTarget;return[g.device newTextureWithDescriptor:d];
}
static BOOL scissor(CGRect box,CGRect page,NSUInteger w,NSUInteger h,MTLScissorRect*out){
  CGRect b=CGRectIntersection(box,page);if(CGRectIsNull(b)||CGRectIsEmpty(b))return NO;
  double sx=w/page.size.width,sy=h/page.size.height;
  NSUInteger x=(NSUInteger)fmax(0,floor((CGRectGetMinX(b)-CGRectGetMinX(page))*sx)),y=(NSUInteger)fmax(0,floor((CGRectGetMaxY(page)-CGRectGetMaxY(b))*sy));
  NSUInteger x2=(NSUInteger)fmin(w,ceil((CGRectGetMaxX(b)-CGRectGetMinX(page))*sx)),y2=(NSUInteger)fmin(h,ceil((CGRectGetMaxY(page)-CGRectGetMinY(b))*sy));
  if(x2<=x||y2<=y)return NO;*out=(MTLScissorRect){x,y,x2-x,y2-y};return YES;
}
static NSData*render(NFSceneGPU*g,NFScene*s,CGRect page,NSUInteger w,NSUInteger h,NSMutableString*r){
  id<MTLTexture>out=tex(g,MTLPixelFormatBGRA8Unorm,w,h,1,MTLStorageModeShared);
  id<MTLTexture>color=g.samples>1?tex(g,MTLPixelFormatBGRA8Unorm,w,h,g.samples,MTLStorageModeMemoryless):out;
  id<MTLTexture>st=tex(g,MTLPixelFormatStencil8,w,h,g.samples,MTLStorageModeMemoryless);if(!out||!color||!st){[r appendString:@"scene_texture_failure\n"];return nil;}
  MTLRenderPassDescriptor*p=[MTLRenderPassDescriptor renderPassDescriptor];p.colorAttachments[0].texture=color;p.colorAttachments[0].loadAction=MTLLoadActionClear;p.colorAttachments[0].clearColor=MTLClearColorMake(1,1,1,1);p.colorAttachments[0].storeAction=g.samples>1?MTLStoreActionMultisampleResolve:MTLStoreActionStore;if(g.samples>1)p.colorAttachments[0].resolveTexture=out;
  p.stencilAttachment.texture=st;p.stencilAttachment.loadAction=MTLLoadActionClear;p.stencilAttachment.clearStencil=0;p.stencilAttachment.storeAction=MTLStoreActionDontCare;
  CFTimeInterval begin=CACurrentMediaTime();id<MTLCommandBuffer>cmd=[g.queue commandBuffer];id<MTLRenderCommandEncoder>e=[cmd renderCommandEncoderWithDescriptor:p];if(!e)return nil;
  [e setCullMode:MTLCullModeNone];[e setFrontFacingWinding:MTLWindingCounterClockwise];[e setStencilReferenceValue:0];
  vector_float4 t={2/page.size.width,2/page.size.height,-1-2*page.origin.x/page.size.width,-1-2*page.origin.y/page.size.height},ident={1,1,0,0};
  const vector_float2 quad[]={{-1,-1},{1,-1},{-1,1},{-1,1},{1,-1},{1,1}};
  NSUInteger draws=0;
  for(NFSceneFill*f in s.fills){
    if(!f.buffer||!f.vertices)continue;MTLScissorRect clip;
    // Both winding and resolve use identical scissor; each resolve clears
    // all nonzero stencil samples, so no per-path full texture clear.
    CGRect b=CGRectIntersection(CGRectInset(f.bounds,-1,-1),f.clip);if(!scissor(b,page,w,h,&clip))continue;
    [e setScissorRect:clip];[e setRenderPipelineState:g.winding];[e setDepthStencilState:f.eo?g.parity:g.nonzero];
    [e setVertexBuffer:f.buffer offset:0 atIndex:0];[e setVertexBytes:&t length:sizeof(t) atIndex:1];vector_float4 c=f.color;[e setFragmentBytes:&c length:sizeof(c) atIndex:0];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:f.vertices];
    [e setRenderPipelineState:g.paint];[e setDepthStencilState:g.resolve];[e setVertexBytes:quad length:sizeof(quad) atIndex:0];[e setVertexBytes:&ident length:sizeof(ident) atIndex:1];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];draws++;
  }
  [e endEncoding];double encode=(CACurrentMediaTime()-begin)*1000;[cmd commit];[cmd waitUntilCompleted];
  double wall=(CACurrentMediaTime()-begin)*1000;if(cmd.status!=MTLCommandBufferStatusCompleted){[r appendFormat:@"scene_gpu_error=%@\n",cmd.error.localizedDescription];return nil;}
  double gpuMs=cmd.GPUEndTime>cmd.GPUStartTime?(cmd.GPUEndTime-cmd.GPUStartTime)*1000:-1;
  [r appendFormat:@"scene_timing,%lux%lu,draws=%lu,encode_ms=%.4f,gpu_ms=%.4f,wall_ms=%.4f\n",(unsigned long)w,(unsigned long)h,(unsigned long)draws,encode,gpuMs,wall];
  NSMutableData*d=[NSMutableData dataWithLength:w*h*4];[out getBytes:d.mutableBytes bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];return d;
}
static NSData*cpu(NFScene*s,CGPDFPageRef pdf,CGRect page,NSUInteger w,NSUInteger h,BOOL full){
  NSMutableData*d=[NSMutableData dataWithLength:w*h*4];CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();CGContextRef c=CGBitmapContextCreate(d.mutableBytes,w,h,8,w*4,cs,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);CGColorSpaceRelease(cs);if(!c)return nil;
  CGContextSetRGBFillColor(c,1,1,1,1);CGContextFillRect(c,CGRectMake(0,0,w,h));
  CGContextScaleCTM(c,w/page.size.width,h/page.size.height);CGContextTranslateCTM(c,-page.origin.x,-page.origin.y);
  if(full)CGContextDrawPDFPage(c,pdf);
  else for(NFSceneFill*f in s.fills){CGContextSaveGState(c);if(!CGRectIsInfinite(f.clip))CGContextClipToRect(c,f.clip);vector_float4 v=f.color;CGContextSetRGBFillColor(c,v.x,v.y,v.z,v.w);CGContextAddPath(c,f.path);if(f.eo)CGContextEOFillPath(c);else CGContextFillPath(c);CGContextRestoreGState(c);}
  CGContextRelease(c);return d;
}
static void compare(NSData*g,NSData*c,NSUInteger w,NSUInteger h,NSString*label,NSMutableString*r){
  if(!g||!c)return;const uint8_t*a=g.bytes,*b=c.bytes;double sum=0,ink=0;uint64_t changed=0,foreground=0,both=0,either=0;
  for(NSUInteger i=0;i<w*h;i++){
    unsigned diff=0,fg=0,ga=0;for(unsigned j=0;j<3;j++){diff+=abs((int)a[4*i+j]-(int)b[4*i+j]);fg+=255-b[4*i+j];ga+=255-a[4*i+j];}
    sum+=diff;ink+=MAX(fg,ga);if(diff>24)changed++;if(fg>24||ga>24)foreground++;both+=fg>96&&ga>96;either+=fg>96||ga>96;
  }
  [r appendFormat:@"scene_compare,%@,%lux%lu,mean_channel_error=%.5f,ink_normalized_error=%.6f,changed_pixels=%llu,foreground_pixels=%llu,ink_iou=%.6f\n",label,(unsigned long)w,(unsigned long)h,sum/(w*h*3),ink?sum/ink:0,(unsigned long long)changed,(unsigned long long)foreground,either?(double)both/either:1];
}
NSString* NFMetalSceneProbePDF(NSData*pdf){
  NSMutableString*r=[NSMutableString stringWithString:@"NF Metal full-scene experiment 2\n"];
  if(!pdf.length||pdf.length>32*1024*1024){[r appendString:@"capture_missing_or_too_large\n"];return r;}
  CGDataProviderRef p=CGDataProviderCreateWithCFData((__bridge CFDataRef)pdf);CGPDFDocumentRef d=p?CGPDFDocumentCreateWithProvider(p):NULL;if(p)CGDataProviderRelease(p);if(!d)return r;
  CGPDFPageRef page=CGPDFDocumentGetPage(d,1);if(!page){CGPDFDocumentRelease(d);return r;}
  CGRect box=CGPDFPageGetBoxRect(page,kCGPDFMediaBox);if(box.size.width<=0||box.size.height<=0){CGPDFDocumentRelease(d);return r;}
  NFScene*s=[NFScene new];CFTimeInterval begin=CACurrentMediaTime();scan(page,s);
  [r appendFormat:@"scene_scan_ms=%.3f\nscene_scan_ok=%d\nscene_limited=%d\nscene_fills=%lu\nscene_glyphs=%lu\nscene_curves=%lu\n",(CACurrentMediaTime()-begin)*1000,!s.bad,s.limited,(unsigned long)s.fills.count,(unsigned long)s.glyphs,(unsigned long)s.curves];
  for(NSString*k in [[s.fontInfo allKeys] sortedArrayUsingSelector:@selector(compare:)])[r appendFormat:@"font,%@,%@\n",k,s.fontInfo[k]];
  for(NSString*k in [[s.unsupported allKeys] sortedArrayUsingSelector:@selector(compare:)])[r appendFormat:@"unsupported,%@,%@\n",k,s.unsupported[k]];
  NFSceneGPU*g=gpu(r);if(!g){CGPDFDocumentRelease(d);return r;}
  NSUInteger w=(NSUInteger)ceil(box.size.width*3.2),h=(NSUInteger)ceil(box.size.height*3.2);double limit=fmin(1,fmin(3000.0/MAX(w,h),sqrt(6000000.0/(w*(double)h))));w=MAX(1,(NSUInteger)(w*limit));h=MAX(1,(NSUInteger)(h*limit));
  double tolerance=.025/fmax(w/box.size.width,h/box.size.height);NSUInteger total=0,skipped=0;begin=CACurrentMediaTime();
  for(NFSceneFill*f in s.fills){
    @autoreleasepool{NSMutableData*data=[NSMutableData data];Mesh m={.data=data,.tol=tolerance};CGPathApply(f.path,&m,elem);closeM(&m);if(m.bad||total+data.length>32*1024*1024){skipped++;continue;}if(data.length){f.buffer=[g.device newBufferWithBytes:data.bytes length:data.length options:MTLResourceStorageModeShared];if(!f.buffer){skipped++;continue;}f.vertices=data.length/sizeof(vector_float2);total+=data.length;}}
  }
  [r appendFormat:@"scene_mesh_ms=%.3f\nscene_mesh_bytes=%lu\nscene_mesh_skipped=%lu\nscene_msaa=%lu\n",(CACurrentMediaTime()-begin)*1000,(unsigned long)total,(unsigned long)skipped,(unsigned long)g.samples];
  for(unsigned i=0;i<2;i++){
    @autoreleasepool{NSUInteger x=i?w:MAX(1,w/2),y=i?h:MAX(1,h/2);NSData*image=render(g,s,box,x,y,r);compare(image,cpu(s,page,box,x,y,NO),x,y,@"supported_geometry",r);compare(image,cpu(s,page,box,x,y,YES),x,y,@"entire_native_pdf",r);}
  }
  // Warm repeated draws reuse buffers; command encoding and GPU timings are
  // separately logged. No image or document content exported.
  for(int i=0;i<3;i++)@autoreleasepool{(void)render(g,s,box,w,h,r);}
  [r appendString:@"Offscreen diagnostic; not a live renderer. Unsupported operations and whole-page differences prevent visible replacement.\n"];CGPDFDocumentRelease(d);return r;
}

@interface NFLiveScene:NSObject
@property(nonatomic,strong) NFSceneGPU *gpu;
@property(nonatomic,strong) NFScene *scene;
@property(nonatomic) CGRect box;
@property(nonatomic) double maxScale;
@property(nonatomic) BOOL busy,failed;
@property(nonatomic) NSUInteger failureReason;
@property(nonatomic) double lastGpuMs;
@property(nonatomic) NSUInteger completedFrames;
@property(nonatomic,strong) id<MTLTexture> msaaTexture,stencilTexture,outTexture;
@end
@implementation NFLiveScene
@end
// Compare AA differences separately from actual missing/incorrect content.
// The original strict test remains a fast path. The alternate test requires
// all significant discrepancies to be near a reference edge, low local
// integrated RGB error, and high binary shape overlap. It cannot pass merely
// because a mostly white page has a low mean pixel error.
static BOOL strictCompare(NSData*a,NSData*b,NSUInteger w,NSUInteger h,double *err,double *iou,NSMutableString*r){
  if(a.length!=w*h*4||b.length!=w*h*4||!w||!h)return NO;
  const uint8_t*x=a.bytes,*y=b.bytes;double sum=0,ink=0,interior=0,local=0,fgRef=0,fgGPU=0;uint64_t both=0,either=0;
  for(NSUInteger v=0;v<h;v++)for(NSUInteger u=0;u<w;u++){
    NSUInteger i=v*w+u;unsigned d=0,p=0,q=0;
    for(unsigned j=0;j<3;j++){d+=abs((int)x[i*4+j]-(int)y[i*4+j]);p+=255-x[i*4+j];q+=255-y[i*4+j];}
    sum+=d;ink+=MAX(p,q);fgRef+=q;fgGPU+=p;both+=p>96&&q>96;either+=p>96||q>96;
    if(d>0){
      BOOL edge=NO;
      NSUInteger minx=u?u-1:0,maxx=MIN(w-1,u+1),miny=v?v-1:0,maxy=MIN(h-1,v+1);
      // Reference-only edge mask: an erroneous extra stroke on blank paper
      // cannot classify itself as an acceptable edge.
      for(NSUInteger yy=miny;yy<=maxy&&!edge;yy++)for(NSUInteger xx=minx;xx<=maxx&&!edge;xx++){
        NSUInteger k=(yy*w+xx)*4;
        for(unsigned c=0;c<3;c++)if(abs((int)y[k+c]-(int)y[i*4+c])>12){edge=YES;break;}
      }
      if(!edge)interior+=d;
    }
  }
  // Integrated color over 4x4 cells, at two offsets to avoid a cell-boundary
  // artifact. This detects actual ink gain/loss or incorrect color despite
  // slight subpixel coverage differences.
  for(unsigned offset=0;offset<2;offset++){
    double pass=0;
    for(NSInteger yy=-(NSInteger)(offset*2);yy<(NSInteger)h;yy+=4)for(NSInteger xx=-(NSInteger)(offset*2);xx<(NSInteger)w;xx+=4){
      int d[3]={0,0,0};
      for(NSInteger v=MAX(0,yy);v<MIN((NSInteger)h,yy+4);v++)for(NSInteger u=MAX(0,xx);u<MIN((NSInteger)w,xx+4);u++){
        NSUInteger k=((NSUInteger)v*w+(NSUInteger)u)*4;for(unsigned c=0;c<3;c++)d[c]+=(int)x[k+c]-(int)y[k+c];
      }pass+=abs(d[0])+abs(d[1])+abs(d[2]);
    }
    local=fmax(local,pass);
  }
  *err=ink?sum/ink:0;*iou=either?(double)both/either:1;
  double interiorError=ink?interior/ink:1,localError=ink?local/ink:1,massError=ink?fabs(fgGPU-fgRef)/ink:1;
  BOOL exact=ink>0&&*err<=.035&&*iou>=.965;
  BOOL edgeOnly=ink>0&&*err<=.10&&*iou>=.97&&interiorError<=.003&&localError<=.035&&massError<=.02;
  [r appendFormat:@"fidelity_detail,%lux%lu,raw=%.6f,interior=%.6f,local_rgb=%.6f,ink_mass=%.6f,iou=%.6f,strict=%d,edge_only=%d\n",(unsigned long)w,(unsigned long)h,*err,interiorError,localError,massError,*iou,exact,edgeOnly];
  return exact||edgeOnly;
}
// Independent native bitmap conversion. No opaque fill that could hide
// missing native tile coverage; both images must actually be opaque.
static NSData *nativeBytesReport(CGImageRef image,NSUInteger w,NSUInteger h,NSMutableString *report,NSString *label){
  if(!image||!w||!h||CGImageGetWidth(image)!=w||CGImageGetHeight(image)!=h||w*(double)h>8500000){[report appendFormat:@"%@ image dimensions invalid actual=%lux%lu expected=%lux%lu\n",label,(unsigned long)(image?CGImageGetWidth(image):0),(unsigned long)(image?CGImageGetHeight(image):0),(unsigned long)w,(unsigned long)h];return nil;}
  NSMutableData *d=[NSMutableData dataWithLength:w*h*4];
  CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
  CGContextRef c=CGBitmapContextCreate(d.mutableBytes,w,h,8,w*4,cs,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);if(!c)return nil;
  CGContextSetBlendMode(c,kCGBlendModeCopy);CGContextDrawImage(c,CGRectMake(0,0,w,h),image);CGContextRelease(c);
  const uint8_t *p=d.bytes;
  NSUInteger alpha=0;unsigned minAlpha=255;
  for(NSUInteger j=0;j<w*h;j++){unsigned a=p[4*j+3];alpha+=a<250;minAlpha=MIN(minAlpha,a);}
  if(alpha){[report appendFormat:@"%@ alpha rejected pixels=%lu min=%u\n",label,(unsigned long)alpha,minAlpha];return nil;}
  return d;
}
static NSData *nativeBytes(CGImageRef image,NSUInteger w,NSUInteger h){
  return nativeBytesReport(image,w,h,nil,nil);
}
// Global overlap alone can miss a small stroke on a large PDF. Require
// localized signed RGB agreement and mutual neighborhood agreement as well.
// A rejected candidate remains native. Thresholds are provisional, not
// a claim of on-device fidelity.
static BOOL independentCompare(NSData *a,NSData *b,NSUInteger w,NSUInteger h,NSMutableString *r){
  if(!a||!b||a.length!=w*h*4||b.length!=w*h*4||!w||!h)return NO;
  if([a isEqualToData:b]){[r appendString:@"exact native pixel match\n"];return YES;}
  double err=1,iou=0;
  BOOL strict=strictCompare(a,b,w,h,&err,&iou,r);
  [r appendFormat:@"strict_gate=%d raw=%.6f iou=%.6f\n",strict,err,iou];
  if(!strict)return NO;
  const uint8_t *x=a.bytes,*y=b.bytes;NSUInteger failed=0;
  for(unsigned offset=0;offset<2;offset++){
    for(NSInteger yy=-(NSInteger)(offset*8);yy<(NSInteger)h;yy+=16){
      for(NSInteger xx=-(NSInteger)(offset*8);xx<(NSInteger)w;xx+=16){
        int delta[3]={0,0,0};unsigned mass=0,bad=0;
        for(NSInteger v=MAX(0,yy);v<MIN((NSInteger)h,yy+16);v++){
          for(NSInteger u=MAX(0,xx);u<MIN((NSInteger)w,xx+16);u++){
            NSUInteger k=((NSUInteger)v*w+(NSUInteger)u)*4;
            int maxDiff=0;
            for(unsigned c=0;c<3;c++){
              int d=(int)x[k+c]-(int)y[k+c];delta[c]+=d;maxDiff=MAX(maxDiff,abs(d));
              mass+=MAX(255-x[k+c],255-y[k+c]);
            }
            if(maxDiff>45){
              BOOL xy=NO,yx=NO;
              for(NSInteger ny=MAX(0,v-1);ny<=MIN((NSInteger)h-1,v+1);ny++){
                for(NSInteger nx=MAX(0,u-1);nx<=MIN((NSInteger)w-1,u+1);nx++){
                  NSUInteger q=((NSUInteger)ny*w+(NSUInteger)nx)*4;int dxy=0,dyx=0;
                  for(unsigned c=0;c<3;c++){dxy=MAX(dxy,abs((int)x[k+c]-(int)y[q+c]));dyx=MAX(dyx,abs((int)y[k+c]-(int)x[q+c]));}
                  xy|=dxy<=36;yx|=dyx<=36;
                }
              }
              if(!xy||!yx)bad++;
            }
          }
        }
        unsigned local=abs(delta[0])+abs(delta[1])+abs(delta[2]);
        if(bad>=2||local>fmax(110,.08*mass))failed++;
      }
    }
  }
  [r appendFormat:@"independent_local_failed_cells=%lu\n",(unsigned long)failed];
  return failed==0;
}
BOOL NFCompareNativeImages(CGImageRef candidate,CGImageRef reference,NSString **report){
  NSMutableString *r=[NSMutableString string];if(!reference||!candidate)return NO;
  NSUInteger w=CGImageGetWidth(reference),h=CGImageGetHeight(reference);
  NSData *a=nativeBytesReport(candidate,w,h,r,@"candidate"),*b=nativeBytesReport(reference,w,h,r,@"native");
  BOOL ok=independentCompare(a,b,w,h,r);
  if(report)*report=r;return ok;
}
static CGRect modelToPDF(CGRect model,CGRect capture,CGRect box){
  return CGRectMake(model.origin.x-capture.origin.x+box.origin.x,
    box.origin.y+capture.size.height-(CGRectGetMaxY(model)-capture.origin.y),
    model.size.width,model.size.height);
}
// Device/queue/pipelines are immutable and shared, geometry is per-page.
static NFSceneGPU *sharedGPU(NSMutableString *r){
  static NFSceneGPU *shared;static dispatch_once_t once;
  dispatch_once(&once,^{shared=gpu(r);});return shared;
}
id NFBuildHybridScene(NSData*pdf,CGImageRef nativeImage,CGRect nativeRect,CGRect captureRect,double desiredScale,NSString**report){
  if(NSThread.isMainThread)return nil;
  NSMutableString*r=[NSMutableString string];if(!pdf.length||pdf.length>32*1024*1024||!nativeImage){if(report)*report=@"capture or independent reference unavailable";return nil;}
  CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)pdf);
  CGPDFDocumentRef doc=provider?CGPDFDocumentCreateWithProvider(provider):NULL;if(provider)CGDataProviderRelease(provider);
  if(!doc){if(report)*report=@"PDF parse failed";return nil;}
  CGPDFPageRef page=CGPDFDocumentGetPage(doc,1);if(!page){CGPDFDocumentRelease(doc);return nil;}
  CGRect box=CGPDFPageGetBoxRect(page,kCGPDFMediaBox);NFScene*s=[NFScene new];scan(page,s);
  [r appendFormat:@"fills=%lu glyphs=%lu curves=%lu unsupported=%@\n",(unsigned long)s.fills.count,(unsigned long)s.glyphs,(unsigned long)s.curves,s.unsupported];
  for(NSString*k in [[s.fontInfo allKeys] sortedArrayUsingSelector:@selector(compare:)])[r appendFormat:@"resource,%@,%@\n",k,s.fontInfo[k]];
  if(s.bad||s.limited||s.unsupported.count||!s.fills.count||box.size.width<=0||box.size.height<=0){
    CGPDFDocumentRelease(doc);if(report)*report=[r copy];return nil;
  }
  NFSceneGPU*g=sharedGPU(r);if(!g){CGPDFDocumentRelease(doc);if(report)*report=r;return nil;}
  double maxScale=fmin(256,fmax(128,desiredScale*4)),tol=.035/maxScale;NSUInteger bytes=0;
  for(NFSceneFill*f in s.fills){
    @autoreleasepool{NSMutableData*data=[NSMutableData data];Mesh m={.data=data,.tol=tol};CGPathApply(f.path,&m,elem);closeM(&m);
      if(m.bad||bytes+data.length>32*1024*1024){CGPDFDocumentRelease(doc);if(report)*report=@"mesh limit";return nil;}
      if(data.length){f.buffer=[g.device newBufferWithBytes:data.bytes length:data.length options:MTLResourceStorageModeShared];if(!f.buffer){CGPDFDocumentRelease(doc);if(report)*report=@"mesh allocation failed";return nil;}f.vertices=data.length/sizeof(vector_float2);bytes+=data.length;}
    }
  }
  [r appendFormat:@"live_max_scale=%.2f mesh_bytes=%lu\n",maxScale,(unsigned long)bytes];
  BOOL passed=YES;
  for(unsigned i=0;i<2;i++){
    @autoreleasepool{
      double k=(i?2600.0:1500.0)/MAX(box.size.width,box.size.height);
      NSUInteger w=MAX(1,(NSUInteger)ceil(box.size.width*k)),h=MAX(1,(NSUInteger)ceil(box.size.height*k));
      NSData*a=render(g,s,box,w,h,r),*b=cpu(s,page,box,w,h,YES);double error=1,iou=0;
      BOOL ok=strictCompare(a,b,w,h,&error,&iou,r);
      [r appendFormat:@"PDF gate %lux%lu error %.6f iou %.6f pass %d\n",(unsigned long)w,(unsigned long)h,error,iou,ok];passed&=ok;
    }
  }
  // The only source of truth for activation is a separately published
  // native tile image, not the PDF recording or a matching adapter bitmap.
  NSUInteger w=CGImageGetWidth(nativeImage),h=CGImageGetHeight(nativeImage);
  CGRect region=modelToPDF(nativeRect,captureRect,box);
  if(w&&h&&w*(double)h<=6000000&&CGRectContainsRect(CGRectInset(box,-.01,-.01),region)){
    NSData *reference=nativeBytes(nativeImage,w,h);
    NSData *candidate=render(g,s,region,w,h,r);
    BOOL ok=independentCompare(candidate,reference,w,h,r);passed&=ok;
    [r appendFormat:@"independent native tile gate %lux%lu pass=%d\n",(unsigned long)w,(unsigned long)h,ok];
  }else passed=NO;
  CGPDFDocumentRelease(doc);if(report)*report=[r copy];if(!passed)return nil;
  NFLiveScene*live=[NFLiveScene new];live.gpu=g;live.scene=s;live.box=box;live.maxScale=maxScale;return live;
}

// Bound all CPU-visible frame storage. A buffer is not eligible for reuse
// until Core Animation releases the CGImage's data provider. Never write
// into the storage of a published image.
static os_unfair_lock poolLock=OS_UNFAIR_LOCK_INIT;
static NSMutableArray<id<MTLBuffer>> *freeBuffers;
static NSUInteger bufferBytes;
static const NSUInteger bufferBudget=192u*1024u*1024u;
static id<MTLBuffer> leaseBuffer(id<MTLDevice> device,NSUInteger bytes){
  os_unfair_lock_lock(&poolLock);
  if(!freeBuffers)freeBuffers=[NSMutableArray array];
  for(NSUInteger i=0;i<freeBuffers.count;i++){
    id<MTLBuffer> b=freeBuffers[i];
    if(b.length>=bytes&&b.length<=bytes+bytes/3){[freeBuffers removeObjectAtIndex:i];os_unfair_lock_unlock(&poolLock);return b;}
  }
  while(freeBuffers.count&&bufferBytes+bytes>bufferBudget){
    id<MTLBuffer> b=freeBuffers.lastObject;bufferBytes-=b.length;[freeBuffers removeLastObject];
  }
  if(bytes>bufferBudget||bufferBytes+bytes>bufferBudget){os_unfair_lock_unlock(&poolLock);return nil;}
  bufferBytes+=bytes;os_unfair_lock_unlock(&poolLock);
  id<MTLBuffer> b=[device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
  if(!b){os_unfair_lock_lock(&poolLock);bufferBytes-=bytes;os_unfair_lock_unlock(&poolLock);}
  else if(b.length!=bytes){os_unfair_lock_lock(&poolLock);bufferBytes=bufferBytes-bytes+b.length;os_unfair_lock_unlock(&poolLock);}
  return b;
}
void NFHybridPurgeFreeBuffers(void){
  os_unfair_lock_lock(&poolLock);for(id<MTLBuffer>b in freeBuffers)bufferBytes-=b.length;[freeBuffers removeAllObjects];os_unfair_lock_unlock(&poolLock);
}
static void returnBuffer(id<MTLBuffer> b){
  if(!b)return;
  os_unfair_lock_lock(&poolLock);if(!freeBuffers)freeBuffers=[NSMutableArray array];[freeBuffers addObject:b];os_unfair_lock_unlock(&poolLock);
}
static void releaseFrameProvider(void *info,const void *data,size_t size){
  (void)data;(void)size;
  id<MTLBuffer> buffer=(__bridge_transfer id<MTLBuffer>)info;returnBuffer(buffer);
}

// Render reusable vectors at current physical-pixel density. The entire
// GPU encode, GPU wait, and GPU-to-shared-buffer blit runs on a worker.
// No nextDrawable, no waitUntilScheduled, no main-thread readback.
// Each caller permits one job per scene.
CGImageRef NFRenderHybridFrame(id scene,CGRect modelRect,CGRect captureRect,NSUInteger w,NSUInteger h,double *gpuMs,double *wallMs) CF_RETURNS_RETAINED;
CGImageRef NFRenderHybridFrame(id scene,CGRect modelRect,CGRect captureRect,NSUInteger w,NSUInteger h,double *gpuMs,double *wallMs){
  if(gpuMs)*gpuMs=0;if(wallMs)*wallMs=0;
  if(NSThread.isMainThread||!scene||!w||!h||w>4096||h>4096||w*(double)h>8500000)return NULL;
  NFLiveScene*s=scene;NFSceneGPU*g=s.gpu;
  if(modelRect.size.width<=0||modelRect.size.height<=0||w/modelRect.size.width>s.maxScale||h/modelRect.size.height>s.maxScale)return NULL;
  CGRect page=modelToPDF(modelRect,captureRect,s.box);
  if(!CGRectContainsRect(CGRectInset(s.box,-.01,-.01),page))return NULL;
  CFTimeInterval started=CACurrentMediaTime();
  NSUInteger stride=(w*4+255)&~(NSUInteger)255,bytes=stride*h;
  id<MTLBuffer>buffer=leaseBuffer(g.device,bytes);if(!buffer)return NULL;
  if(s.outTexture.width!=w||s.outTexture.height!=h){
    s.outTexture=tex(g,MTLPixelFormatBGRA8Unorm,w,h,1,MTLStorageModePrivate);
    s.stencilTexture=tex(g,MTLPixelFormatStencil8,w,h,g.samples,MTLStorageModeMemoryless);
    s.msaaTexture=g.samples>1?tex(g,MTLPixelFormatBGRA8Unorm,w,h,g.samples,MTLStorageModeMemoryless):nil;
  }
  id<MTLTexture>out=s.outTexture,color=g.samples>1?s.msaaTexture:out,st=s.stencilTexture;
  if(!out||!color||!st){returnBuffer(buffer);return NULL;}
  MTLRenderPassDescriptor*p=[MTLRenderPassDescriptor renderPassDescriptor];
  p.colorAttachments[0].texture=color;p.colorAttachments[0].loadAction=MTLLoadActionClear;p.colorAttachments[0].clearColor=MTLClearColorMake(1,1,1,1);
  p.colorAttachments[0].storeAction=g.samples>1?MTLStoreActionMultisampleResolve:MTLStoreActionStore;if(g.samples>1)p.colorAttachments[0].resolveTexture=out;
  p.stencilAttachment.texture=st;p.stencilAttachment.loadAction=MTLLoadActionClear;p.stencilAttachment.clearStencil=0;p.stencilAttachment.storeAction=MTLStoreActionDontCare;
  id<MTLCommandBuffer>cmd=[g.queue commandBuffer];id<MTLRenderCommandEncoder>e=[cmd renderCommandEncoderWithDescriptor:p];
  if(!e){returnBuffer(buffer);return NULL;}
  [e setCullMode:MTLCullModeNone];[e setFrontFacingWinding:MTLWindingCounterClockwise];[e setStencilReferenceValue:0];
  vector_float4 t={2/page.size.width,2/page.size.height,-1-2*page.origin.x/page.size.width,-1-2*page.origin.y/page.size.height},ident={1,1,0,0};
  const vector_float2 quad[]={{-1,-1},{1,-1},{-1,1},{-1,1},{1,-1},{1,1}};
  for(NFSceneFill*f in s.scene.fills){
    if(!f.buffer||!f.vertices)continue;MTLScissorRect clip;
    CGRect b=CGRectIntersection(CGRectInset(f.bounds,-1,-1),f.clip);if(!scissor(b,page,w,h,&clip))continue;
    [e setScissorRect:clip];[e setRenderPipelineState:g.winding];[e setDepthStencilState:f.eo?g.parity:g.nonzero];[e setVertexBuffer:f.buffer offset:0 atIndex:0];[e setVertexBytes:&t length:sizeof(t) atIndex:1];
    vector_float4 c=f.color;[e setFragmentBytes:&c length:sizeof(c) atIndex:0];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:f.vertices];
    [e setRenderPipelineState:g.paint];[e setDepthStencilState:g.resolve];[e setVertexBytes:quad length:sizeof(quad) atIndex:0];[e setVertexBytes:&ident length:sizeof(ident) atIndex:1];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
  }
  [e endEncoding];
  id<MTLBlitCommandEncoder>blit=[cmd blitCommandEncoder];if(!blit){returnBuffer(buffer);return NULL;}
  [blit copyFromTexture:out sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(w,h,1) toBuffer:buffer destinationOffset:0 destinationBytesPerRow:stride destinationBytesPerImage:bytes];
  [blit endEncoding];[cmd commit];[cmd waitUntilCompleted];
  if(gpuMs&&cmd.GPUEndTime>cmd.GPUStartTime)*gpuMs=(cmd.GPUEndTime-cmd.GPUStartTime)*1000;
  if(wallMs)*wallMs=(CACurrentMediaTime()-started)*1000;
  if(cmd.status!=MTLCommandBufferStatusCompleted){returnBuffer(buffer);return NULL;}
  // Provider retains the Metal buffer until the final image consumer is done.
  void *info=(__bridge_retained void *)buffer;
  CGDataProviderRef provider=CGDataProviderCreateWithData(info,buffer.contents,bytes,releaseFrameProvider);
  if(!provider){releaseFrameProvider(info,NULL,0);return NULL;}
  CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
  CGImageRef image=CGImageCreate(w,h,8,32,stride,cs,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little,provider,NULL,true,kCGRenderingIntentDefault);
  CGColorSpaceRelease(cs);CGDataProviderRelease(provider);return image;
}
