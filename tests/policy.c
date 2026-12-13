#include <assert.h>
#include "../Policy.h"
int main(void){
    assert(SFDevice("iPhone15,3","20F66"));
    assert(!SFDevice("iPhone14,6","20B101")&&!SFDevice("iPhone15,3","20F67")&&!SFDevice(NULL,"20F66"));
    for(int band=-2; band<=210; band++) for(int state=0; state<256; state++){
        SFEntry e={57,band,91,0,state};
        assert(SFEligible(e,false)==(band==0&&(state==1||state==5)));
        assert(SFEligible(e,true)==(band==40&&(state==1||state==5)));
    }
    SFEntry a={2,0,9,0,1},b=a;
    assert(SFUnchanged(a,b,1,1)&&!SFUnchanged(a,b,0,0)&&!SFUnchanged(a,b,96,98));
    b.data++; assert(!SFUnchanged(a,b,1,1));
    b=a; b.band=100; assert(!SFUnchanged(a,b,1,1));
    b=a; b.pid=1; assert(!SFEligible(b,false));
}
