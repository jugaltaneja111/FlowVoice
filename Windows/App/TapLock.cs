using System;

namespace FlowVoice;
// Tells holding to talk from a double tap, which keeps a dictation going after the keys are let go.
// Times are the milliseconds Windows gives each key press. They start again from zero after 49 days, so only differences count.
sealed class TapLock(bool on,uint pressed,uint ready) {
    // A press shorter than Short may be the first of two. The second one has Gap to follow.
    internal const int Short=300,Gap=400;
    internal enum Step { Go, Wait, Stop, Tap }
    uint? released;
    static long Since(uint from,uint to)=>unchecked((int)(to-from));
    // Asked again and again while a hold lasts. Opening the microphone can take longer than a tap, so the time since it was ready counts too.
    internal Step Look(bool held,uint now){
        if(released is {} let)return Since(let,now)>Gap?Step.Tap:Step.Wait;
        if(held)return Step.Go;
        if(!on || Since(pressed,now)>Short && Since(ready,now)>Short)return Step.Stop;
        released=now;return Step.Wait;
    }
    // Another press during the same hold. Windows does not repeat a shortcut that stays down, so it is always a new one.
    internal bool Again(uint at)=>on && (released!=null || Since(pressed,at)<=Short+Gap);
    internal static void Check(){
        static void Need(bool ok,string what){if(!ok)throw new Exception("Double tap: "+what);}
        var hold=new TapLock(true,1000,1080);
        Need(hold.Look(true,1100)==Step.Go && hold.Look(true,5000)==Step.Go && !hold.Again(5000) && hold.Look(false,5010)==Step.Stop,"holding");
        var tap=new TapLock(true,1000,1080);
        Need(tap.Look(false,1150)==Step.Wait && tap.Look(false,1500)==Step.Wait && tap.Look(true,1520)==Step.Wait && tap.Again(1520),"two taps");
        tap=new(true,1000,1080);
        Need(tap.Look(false,1150)==Step.Wait && tap.Look(false,1551)==Step.Tap,"one tap");
        // A slow microphone: both taps are over before it is ready.
        tap=new(true,1000,1900);
        Need(tap.Look(false,1910)==Step.Wait && tap.Again(1300),"slow microphone");
        tap=new(true,1000,1900);Need(tap.Look(true,1910)==Step.Go && tap.Again(1300) && !tap.Again(1800),"slow microphone, second tap held");
        tap=new(false,1000,1080);Need(!tap.Again(1200) && tap.Look(false,1150)==Step.Stop,"switched off");
        tap=new(true,uint.MaxValue-50,20);Need(tap.Look(false,100)==Step.Wait && tap.Again(200),"clock starting again");
    }
}
