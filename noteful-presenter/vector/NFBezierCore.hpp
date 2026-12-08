#pragma once
// Portable geometry kernel. Model-space cubic curves are retained exactly
// (apart from floating-point rounding), split only at y extrema.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>
#include <limits>
namespace nf {
struct P { double x,y; };
struct C { P p[4]; };
inline P mix(P a,P b,double t){return {a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t};}
inline P eval(const C&c,double t){P a=mix(c.p[0],c.p[1],t),b=mix(c.p[1],c.p[2],t),d=mix(c.p[2],c.p[3],t);return mix(mix(a,b,t),mix(b,d,t),t);}
inline void split(const C&c,double t,C&l,C&r){
 P a=mix(c.p[0],c.p[1],t),b=mix(c.p[1],c.p[2],t),d=mix(c.p[2],c.p[3],t);
 P e=mix(a,b,t),f=mix(b,d,t),g=mix(e,f,t);
 l={{c.p[0],a,e,g}};r={{g,f,d,c.p[3]}};
}
inline C line(P a,P b){return {{a,mix(a,b,1.0/3),mix(a,b,2.0/3),b}};}
inline C quadratic(P a,P b,P c){return {{a,mix(a,b,2.0/3),mix(c,b,2.0/3),c}};}
inline std::vector<double> yExtrema(const C&c){
 // derivative / 3 = A*t^2+B*t+C
 double A=-c.p[0].y+3*c.p[1].y-3*c.p[2].y+c.p[3].y;
 double B=2*(c.p[0].y-2*c.p[1].y+c.p[2].y),D=c.p[1].y-c.p[0].y;
 std::vector<double> roots; double e=std::numeric_limits<double>::epsilon()*64*std::max({std::abs(A),std::abs(B),std::abs(D)});
 auto append=[&](double x){if(std::isfinite(x)&&x>1e-12&&x<1-1e-12)roots.push_back(x);};
 if(std::abs(A)<=e){if(std::abs(B)>e)append(-D/B);}
 else {double delta=B*B-4*A*D;if(delta>=0){double q=-.5*(B+std::copysign(std::sqrt(delta),B));if(q){append(q/A);append(D/q);}else append(-B/(2*A));}}
 std::sort(roots.begin(),roots.end());roots.erase(std::unique(roots.begin(),roots.end(),[](double a,double b){return std::abs(a-b)<1e-10;}),roots.end());return roots;
}
inline void monotone(const C&source,std::vector<C>&out){
 C rest=source; double last=0;
 for(double t:yExtrema(source)){C l,r;split(rest,(t-last)/(1-last),l,r);out.push_back(l);rest=r;last=t;}
 out.push_back(rest);
}
inline int crossing(const C&c,P q){
 double y0=c.p[0].y,y1=c.p[3].y,low=std::min(y0,y1),high=std::max(y0,y1);
 if(q.y<low||q.y>=high||y0==y1)return 0;
 double xmin=std::min({c.p[0].x,c.p[1].x,c.p[2].x,c.p[3].x});
 double xmax=std::max({c.p[0].x,c.p[1].x,c.p[2].x,c.p[3].x});
 int sign=y1>y0?1:-1;if(q.x>=xmax)return 0;if(q.x<xmin)return sign;
 double a=0,b=1;for(int i=0;i<48;i++){double t=(a+b)*.5;bool above=eval(c,t).y>q.y;if(above==(sign>0))b=t;else a=t;}
 return eval(c,(a+b)*.5).x>q.x?sign:0;
}
inline int winding(const std::vector<C>&cs,P q){int w=0;for(const C&c:cs)w+=crossing(c,q);return w;}
struct Bin {uint32_t first,count;};
struct Bins {std::vector<Bin> bins;std::vector<uint32_t> indices;};
inline bool buildBins(const std::vector<C>&curves,double low,double high,uint32_t n,size_t maxEntries,Bins &out){
 out={};if(!n||n>256||!std::isfinite(low)||!std::isfinite(high)||!(high>low)||curves.size()>UINT32_MAX)return false;
 std::vector<std::vector<uint32_t>> rows(n);size_t total=0;
 for(uint32_t i=0;i<curves.size();i++){
  double a=std::min(curves[i].p[0].y,curves[i].p[3].y),b=std::max(curves[i].p[0].y,curves[i].p[3].y);
  if(!(b>a))continue;
  if(a<low||b>high)return false;
  // Conservatively include neighbors at bin boundaries to absorb float rounding.
  auto bin=[&](double y){return std::min((int)n-1,std::max(0,(int)std::floor((y-low)/(high-low)*n)));};
  int first=std::max(0,bin(a)-1),last=std::min((int)n-1,bin(b)+1);
  if((size_t)(last-first+1)>maxEntries-total)return false;
  for(int j=first;j<=last;j++)rows[j].push_back(i);
  total+=last-first+1;
 }
 for(auto&r:rows){out.bins.push_back({(uint32_t)out.indices.size(),(uint32_t)r.size()});out.indices.insert(out.indices.end(),r.begin(),r.end());}
 return true;
}
}
