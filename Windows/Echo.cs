using System;
using System.Linq;
using System.Numerics;

namespace FlowVoice;

// Without headphones the microphone also hears the PC. This takes that sound out of the
// microphone side, so other people's words are not written down as the user's.
//
// The two recordings drift by some milliseconds, which rules out subtracting one from the other
// sample by sample. Instead, the loudness of each frequency band is compared: what the PC played
// a moment ago predicts how loud its echo is, and only sound well above that is kept.
static class Echo {
    const int Size=512,Hop=256,Bands=40,Before=4,Tail=18;
    const double Second=16000d/Hop;

    // Without echo, for example with headphones, the microphone is returned untouched.
    internal static byte[] Remove(byte[] mic,byte[] played,out bool leaked) {
        leaked=false;
        int count=Math.Min(mic.Length,played.Length)/2;
        int frames=(count-Size)/Hop+1;
        if(frames<20)return mic;
        var window=new double[Size];
        for(int i=0;i<Size;i++)window[i]=Math.Sqrt(.5-.5*Math.Cos(2*Math.PI*i/Size));
        var band=new int[Size/2+1];
        // Narrow bands at the bottom, wider ones above, as speech needs.
        for(int k=0;k<band.Length;k++)band[k]=Math.Min(Bands-1,(int)(Bands*Math.Log(1+k/8d)/Math.Log(1+Size/16d)));

        var m=new float[frames,Bands];var p=new float[frames,Bands];
        var a=new Complex[Size];
        for(int f=0;f<frames;f++) {
            // Two real signals share one transform.
            for(int i=0;i<Size;i++)a[i]=new(Sample(mic,f*Hop+i)*window[i],Sample(played,f*Hop+i)*window[i]);
            Transform(a,false);
            for(int k=1;k<=Size/2;k++) {
                var x=a[k];var y=Complex.Conjugate(a[Size-k]);
                m[f,band[k]]+=(float)Power((x+y)/2);p[f,band[k]]+=(float)Power((x-y)/2);
            }
        }

        // How loud the echo could be at each moment: the loudest recent sound, fading as a room does.
        var heard=new float[frames,Bands];
        for(int b=0;b<Bands;b++) {
            double fading=0;
            for(int f=0;f<frames;f++) {
                double now=0;
                for(int n=f-2;n<=Math.Min(frames-1,f+Before);n++)if(n>=0)now=Math.Max(now,p[n,b]);
                fading=Math.Max(now,fading*.72);heard[f,b]=(float)fading;
            }
        }

        // The share of playback that reaches the microphone, learned nearby in time for every band.
        // The middle value is used, so moments when the user speaks as well do not raise it.
        var gain=new float[frames,Bands];
        int step=(int)(5*Second),reach=(int)(25*Second);
        var ratios=new double[2*reach+step+1];var levels=new double[frames];
        for(int b=0;b<Bands;b++) {
            for(int f=0;f<frames;f++)levels[f]=heard[f,b];
            Array.Sort(levels);
            // Only clearly audible playback says anything about the echo.
            double loud=Math.Max(levels[(int)(frames*.95)]*.02,1);
            double whole=0;
            for(int pass=0;pass<2;pass++)
                for(int from=0;from<frames;from+=pass==0?frames:step) {
                    int n=0,first=pass==0?0:Math.Max(0,from-reach),last=pass==0?frames:Math.Min(frames,from+step+reach);
                    int stride=Math.Max(1,(last-first)/ratios.Length+1);
                    for(int f=first;f<last;f+=stride)if(heard[f,b]>loud)ratios[n++]=m[f,b]/heard[f,b];
                    double value=whole;
                    if(n>=(pass==0?20:200)){Array.Sort(ratios,0,n);value=ratios[n/2];}
                    if(pass==0){whole=value;break;}
                    for(int f=from;f<Math.Min(frames,from+step);f++)gain[f,b]=(float)value;
                }
        }

        // Steady room noise in each band.
        var hum=new double[Bands];
        for(int b=0;b<Bands;b++){for(int f=0;f<frames;f++)levels[f]=m[f,b];Array.Sort(levels);hum[b]=levels[frames/10];}

        // Many microphones change their own volume. When the microphone rises and falls with the playback
        // across the bands, all of it is echo and the prediction follows the volume. A person speaking
        // over the playback breaks that likeness.
        var alike=new double[frames];var lift=new double[frames];
        {
            var x=new double[frames,Bands];var y=new double[frames,Bands];
            for(int b=2;b<Bands;b++) {
                double mx=0,my=0;int n=0;
                for(int f=0;f<frames;f++) {
                    x[f,b]=Math.Log(m[f,b]+hum[b]+1);y[f,b]=Math.Log(gain[f,b]*heard[f,b]+hum[b]+1);
                    if(gain[f,b]*heard[f,b]>hum[b]){mx+=x[f,b];my+=y[f,b];n++;}
                }
                if(n>0){mx/=n;my/=n;}
                for(int f=0;f<frames;f++){x[f,b]-=mx;y[f,b]-=my;}
            }
            int near=(int)(Span*Second);
            var over=new double[Bands-2];
            for(int f=0;f<frames;f++) {
                double sx=0,sy=0,xx=0,yy=0,xy=0;int n=0;
                for(int t=Math.Max(0,f-near);t<=Math.Min(frames-1,f+near);t++)for(int b=2;b<Bands;b++) {
                    double u=x[t,b],v=y[t,b];sx+=u;sy+=v;xx+=u*u;yy+=v*v;xy+=u*v;n++;
                }
                double dx=xx-sx*sx/n,dy=yy-sy*sy/n;
                alike[f]=dx<=0 || dy<=0?0:(xy-sx*sy/n)/Math.Sqrt(dx*dy);
                for(int b=2;b<Bands;b++)over[b-2]=m[f,b]/(gain[f,b]*heard[f,b]+hum[b]+1);
                Array.Sort(over);lift[f]=Math.Clamp(over[over.Length/2],1,30);
            }
        }
        double total=0;int busy=0,echoing=0;var sums=new double[frames];
        for(int f=0;f<frames;f++){for(int b=2;b<Bands;b++)sums[f]+=heard[f,b];total=Math.Max(total,sums[f]);}
        for(int f=0;f<frames;f++)if(sums[f]>total*.01 && sums[f]>1e6){busy++;if(alike[f]>Same)echoing++;}
        Share=busy==0?0:(double)echoing/busy;
        if(busy<Second || Share<.2)return mic;
        leaked=true;

        // What is left above the predicted echo, per band, and whether it adds up to someone speaking.
        var keep=new float[frames,Bands];var voice=new double[frames];
        for(int f=0;f<frames;f++) {
            double left=0,all=0;
            for(int b=2;b<Bands;b++) {
                double echo=gain[f,b]*heard[f,b]*Margin*(alike[f]>Same?lift[f]:1)+hum[b]*3;
                double part=m[f,b]<=0?0:Math.Max(0,1-echo/m[f,b]);
                keep[f,b]=(float)part;left+=part;all++;
            }
            voice[f]=left/all;
        }
        // Speech lasts. Single surviving frames are echo that was louder than predicted.
        var open=new double[frames];int half=(int)(.16*Second);
        double sum=0;
        for(int f=0;f<Math.Min(half,frames);f++)sum+=voice[f];
        for(int f=0;f<frames;f++) {
            if(f+half<frames)sum+=voice[f+half];
            if(f-half-1>=0)sum-=voice[f-half-1];
            open[f]=sum/(2*half+1);
        }
        var pass2=new bool[frames];int hold=(int)(.3*Second);
        for(int f=0;f<frames;f++)if(open[f]>Needed)for(int n=Math.Max(0,f-hold);n<=Math.Min(frames-1,f+hold);n++)pass2[n]=true;

        var output=new double[count];
        for(int f=0;f<frames;f++) {
            if(!pass2[f])continue;
            for(int i=0;i<Size;i++)a[i]=new(Sample(mic,f*Hop+i)*window[i],0);
            Transform(a,false);
            a[0]=0;
            for(int k=1;k<=Size/2;k++) {
                double g=Math.Sqrt(band[k]<2?0:keep[f,band[k]]);
                a[k]*=g;if(k<Size/2)a[Size-k]*=g;
            }
            Transform(a,true);
            for(int i=0;i<Size;i++)output[f*Hop+i]+=a[i].Real*window[i];
        }
        var result=new byte[mic.Length];
        for(int i=0;i<count;i++)BitConverter.TryWriteBytes(result.AsSpan(i*2),(short)Math.Clamp(output[i],-32768,32767));
        return result;
    }
    const double Margin=4,Needed=.3,Same=.4,Span=.8;
    internal static double Share;

    static double Sample(byte[] pcm,int i)=>BitConverter.ToInt16(pcm,i*2);
    static double Power(Complex c)=>c.Real*c.Real+c.Imaginary*c.Imaginary;
    static readonly Complex[] turns=Enumerable.Range(0,Size/2).Select(i=>Complex.FromPolarCoordinates(1,-2*Math.PI*i/Size)).ToArray();
    static void Transform(Complex[] a,bool back) {
        for(int i=1,j=0;i<Size;i++) {
            int bit=Size>>1;
            for(;(j&bit)!=0;bit>>=1)j^=bit;
            j^=bit;
            if(i<j)(a[i],a[j])=(a[j],a[i]);
        }
        for(int length=2;length<=Size;length<<=1)
            for(int from=0;from<Size;from+=length)
                for(int i=0;i<length/2;i++) {
                    var w=turns[i*(Size/length)];if(back)w=Complex.Conjugate(w);
                    var x=a[from+i];var y=a[from+i+length/2]*w;
                    a[from+i]=x+y;a[from+i+length/2]=x-y;
                }
        if(back)for(int i=0;i<Size;i++)a[i]/=Size;
    }

    internal static void Check() {
        // Noise that comes and goes like speech, in changing bands.
        static double[] Talk(int seed,int seconds) {
            var random=new Random(seed);var x=new double[seconds*16000];
            for(int at=0;at<x.Length;) {
                int length=random.Next(1600,4800);double pitch=random.Next(100,240),peak=random.Next(400,3000);
                bool rest=random.NextDouble()<.25;
                for(int i=0;i<length && at<x.Length;i++,at++) {
                    double t=at/16000d,v=0;
                    if(!rest)for(int h=1;h<=24;h++){double hz=pitch*h;v+=Math.Sin(2*Math.PI*hz*t+h*h)*Math.Exp(-Math.Pow((hz-peak)/500,2))+.02*Math.Sin(2*Math.PI*hz*t+h);}
                    x[at]=v*Math.Sin(Math.PI*i/length)*2500;
                }
            }
            return x;
        }
        static byte[] Pcm(Func<int,double> f,int count){var b=new byte[count*2];for(int i=0;i<count;i++)BitConverter.TryWriteBytes(b.AsSpan(i*2),(short)Math.Clamp(f(i),-32768,32767));return b;}
        static double Loud(byte[] b,int from,int to){double s=0;for(int i=from*16000;i<to*16000;i++){double v=Sample(b,i);s+=v*v;}return Math.Sqrt(s/((to-from)*16000));}
        int n=40*16000;var far=Talk(1,40);var own=Talk(2,40);var hiss=new Random(5);
        double Leak(int i)=>(i<600?0:far[i-600]*.3+(i<2200?0:far[i-2200]*.12))+hiss.Next(-9,10);
        bool Mine(int i)=>i/16000 is >=20 and <26;
        var played=Pcm(i=>Mine(i)?0:far[i],n);
        double Room(int i)=>i>=600 && Mine(i-600)?hiss.Next(-9,10):Leak(i);
        var alone=Remove(Pcm(Room,n),played,out bool a);
        var both=Remove(Pcm(i=>Room(i)+(Mine(i)?own[i]*.5:0),n),played,out bool b);
        var headset=Pcm(i=>own[i]*.5+hiss.Next(-9,10),n);
        if(!a || Loud(alone,0,40)>20 || !b || Loud(both,1,19)>20 || Loud(both,21,25)<.6*Loud(headset,21,25))
            throw new Exception($"Echo {a} {Loud(alone,0,40):0} {b} {Loud(both,1,19):0} {Loud(both,21,25):0} of {Loud(headset,21,25):0}");
        if(!ReferenceEquals(Remove(headset,played,out bool c),headset) || c)throw new Exception("Headset "+Share);
    }
}
