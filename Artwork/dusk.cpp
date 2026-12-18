// Original, periodic landscape. Rendered offline only. Coordinates use the image height.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>
using namespace std;
constexpr int W=1920,H=1080,N=288;
constexpr double pi=3.141592653589793;
struct RGB {
    double r,g,b;
    RGB operator+(RGB c)const{return {r+c.r,g+c.g,b+c.b};}
    RGB operator*(double f)const{return {r*f,g*f,b*f};}
};
double sat(double t){return clamp(t,0.,1.);}
double smooth(double t){ t=sat(t);return t*t*(3-2*t); }
RGB mix(RGB a,RGB b,double t){return a*(1-sat(t))+b*sat(t);}
double noise(int i){
    unsigned a=unsigned(i)*0x9345abcdU;
    a=(a^(a>>13))*0x349ff213U;
    return double(a^(a>>16))/4294967296.;
}
double fbm(double x) {
    double f=0;
    for(double s=1;s<1024;s*=2.04) {
        double q=x*s, a=floor(q);
        f+=(noise(a)*(1-(q-a))+noise(a+1)*(q-a)-0.5)/pow(s,.8);
    }
    return f;
}
constexpr double lake=.672, sx=.634, sy=.363;
double ridge(int n, double x) {
    return .485+.052*n +.06*sin((n+3.2)*x*1.6+n*1.3)
        +.115*fbm(5*x+29*n+25) - (.32+.02*n)*pow(abs(x-.57)*1.85,1.6);
}
RGB sky(double x,double y, bool icon=false) {
    double d=hypot((x-sx)*(icon?1.:double(W)/H),y-sy);
    RGB c=mix({24,65,97},{248,148,126},smooth(y*1.88+.025));
    c=mix(c,{255,205,145},smooth((y-.29)*4.5));
    c=c+RGB{52,33,9}*exp(-6*d);
    c=mix(c,{255,247,203},smooth(((icon?.132:.083)-d)*1100));
    if (icon) {
        for(int i=0;i<3;i++) {
            double h=.49+.121*i+.116*sin(5.*x-.4+2*i);
            c=mix(c,RGB{43,100,123}*(1.36-.46*i),smooth((y-h)*1024));
        }
        return c;
    }
    RGB colors[]={{213,125,128},{158,101,128},{110,89,124},{71,78,111},{29,64,87},{15,39,57}};
    for(int i=0;i<6;i++){
        double h=ridge(i,x);
        c=mix(c,colors[i]+RGB{38,21,15}*sat((y-h)*5),smooth((y-h)*680));
    }
    return c;
}
vector<RGB> base(W*H);
void output(RGB c,unsigned char *p) {
    p[0]=clamp(c.r+.5,0.,255.);p[1]=clamp(c.g+.5,0.,255.);p[2]=clamp(c.b+.5,0.,255.);
}
int main(int argc,char**) {
    if(argc>1) {
        // The icon has a separate crop and simplified contours for small sizes.
        for(int j=0;j<1024;j++)for(int i=0;i<1024;i++){
            double x=(i-100.)/824., y=(j-100.)/824.;
            double a=max(abs(x-.5)-.277,0.), b=max(abs(y-.5)-.277,0.);
            unsigned char p[4];
            output(sky(x,y,true),p);
            p[3]=255*smooth((.223-hypot(a,b))*824.);
            fwrite(p,1,4,stdout);
        }
        return 0;
    }
    for(int i=0;i<W;i++) {
        double x=double(i)/W;
        for(int j=0;j<lake*H;j++)
            base[j*W+i]=sky(x,double(j)/H);
    }
    vector<unsigned char> buf(3*W*H);
    for(int frame=0;frame<N;frame++) {
        double t=frame*2*pi/N;
        for(int j=0;j<H;j++) {
            double y=double(j)/H,z=max(0.,(y-lake)/(1-lake));
            double phase=264*log(1+3*z)+3*t;
            double wave=.5*sin(phase)+.3*sin(phase*1.7-.1*t+4*t+73*z)+.2*sin(800*z+6*t);
            double line=noise(j);
            for(int i=0;i<W;i++){
                double x=double(i)/W;
                RGB c=base[j*W+i];
                if(y>=lake) {
                    double w=wave+.58*sin(x*57+phase+2*t)+.29*sin(128*x-342*z+t)+.18*sin(x*283+phase);
                    int yy=clamp(int(H*(lake-.31*z+.016*w*(.18+z)+.012*z*(line-.5))),0,int(lake*H)-1);
                    c=mix(base[yy*W+i],{9,32,60},.21+.6*z);
                    c=c+RGB{12,9,7}*(w*.6+line-.6);
                    double a=(x-sx+.012*w)/(.015+.086*z);
                    double streak=sat((line+.29*w-.51)*5);
                    c=mix(c,{255,178,110},exp(-a*a)*(.3+streak*.64)*(1.-.48*z));
                    c=mix(c,{255,236,166},exp(-6*a*a)*streak*.93);
                } else if (y>.4&&y<.675){
                    double u=y-.58-.019*sin(11*x+t)-.008*sin(19*x-t);
                    c=mix(c,{255,187,156},.16*exp(-740*u*u)*smooth((.668-y)*45));
                }
                output(c,&buf[(j*W+i)*3]);
            }
        }
        fwrite(buf.data(),1,buf.size(),stdout);
    }
}
