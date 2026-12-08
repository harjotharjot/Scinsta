#include "../NFBezierCore.hpp"
#include <cassert>
#include <cstdio>
using namespace nf;
static void rectangle(std::vector<C>&v,double a,double b,double c,double d,bool reverse=false){
 P p[]={{a,b},{c,b},{c,d},{a,d}};for(int i=0;i<4;i++){int k=reverse?3-i:i,j=reverse?(k+3)%4:(k+1)%4;monotone(line(p[k],p[j]),v);}
}
int main(){
 std::vector<C> r;rectangle(r,0,0,10,10);assert(winding(r,{5,5})==1);assert(!winding(r,{15,5}));assert(!winding(r,{-5,5}));assert(!winding(r,{5,10}));
 rectangle(r,2,2,8,8,true);assert(!winding(r,{5,5}));assert(winding(r,{1,1})==1);
 C c={{{0,0},{2,10},{8,-10},{10,0}}};auto roots=yExtrema(c);assert(roots.size()==2);
 std::vector<C> s;monotone(c,s);assert(s.size()==3);
 double times[]={0,roots[0],roots[1],1};for(int i=0;i<3;i++)for(int j=0;j<=100;j++){
  double t=j/100.;P a=eval(s[i],t),b=eval(c,times[i]+(times[i+1]-times[i])*t);
  assert(std::hypot(a.x-b.x,a.y-b.y)<1e-10);
 }
 Bins bins;assert(buildBins(r,0,10,16,10000,bins));
 for(int y=0;y<100;y++)for(int x=-10;x<110;x++){P p={x*.1+.01,y*.1+.01};uint32_t n=std::min(15u,(uint32_t)(p.y/10*16));Bin b=bins.bins[n];int w=0;for(uint32_t j=0;j<b.count;j++)w+=crossing(r[bins.indices[b.first+j]],p);assert(w==winding(r,p));}
 assert(!buildBins(r,0,10,16,1,bins));assert(!buildBins(r,0,0,16,100,bins));assert(!buildBins(r,1,9,16,100,bins));
 // Nonzero and even-odd remain distinct. Two same-direction paths overlap.
 r.clear();rectangle(r,0,0,10,10);rectangle(r,2,2,8,8);assert(winding(r,{5,5})==2);
 // Reversal and tangent extrema preserve oriented crossing behavior.
 s.clear();monotone(quadratic({0,0},{5,10},{10,0}),s);s.push_back(line({10,0},{0,0}));assert(winding(s,{5,2})==-1);assert(!winding(s,{5,6}));
 puts("Native curve geometry: all assertions passed (curve split, winding, holes, bins, budgets).");
}
