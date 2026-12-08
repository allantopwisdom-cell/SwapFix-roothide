#include "PanelModel.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    SFPanelModel m=sf_defaults(); assert(m.capacity==2 && m.swap_all && sf_selected_count(&m)==0); puts("PASS defaults");
    for (size_t i=0;i<SF_CAPACITY_COUNT;i++) { assert(sf_set_capacity(&m,i)); assert(m.capacity==i); } puts("PASS five choices");
    assert(!sf_set_capacity(&m,5) && m.capacity==4); assert(!sf_set_capacity(NULL,0)); puts("PASS capacity bounds");
    assert(sf_set_app(&m,1,true)); assert(sf_set_app(&m,1,true)); assert(sf_selected_count(&m)==1); puts("PASS duplicate selection");
    assert(sf_set_app(&m,3,true)); assert(sf_selected_count(&m)==2); assert(sf_set_app(&m,1,false)); assert(sf_selected_count(&m)==1 && m.selected[3]); puts("PASS selection removal");
    assert(!sf_set_app(&m,4,true) && sf_selected_count(&m)==1); assert(!sf_set_app(NULL,0,true)); puts("PASS app bounds");
    m.swap_all=false; assert(!m.swap_all); assert(m.capacity==4 && m.selected[3]); puts("PASS independent switch");
    SFPanelModel fresh=sf_defaults(); assert(fresh.capacity==2 && fresh.swap_all && sf_selected_count(&fresh)==0); puts("PASS fresh session");
    return 0;
}
