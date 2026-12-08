#include "PanelModel.h"
const char *const SF_CAPACITY_VALUES[] = {"0.625","1","2","3","4"};
const char *const SF_CAPACITY_LABELS[] = {"640 MB","1 GB","2 GB","3 GB","4 GB"};
/* Synthetic records only; never enumerate installed applications. */
const char *const SF_APP_IDS[] = {"example.fixture.notes","example.fixture.reader","example.fixture.maps","example.fixture.music"};
const char *const SF_APP_NAMES[] = {"Notes (fixture)","Reader (fixture)","Maps (fixture)","Music (fixture)"};
SFPanelModel sf_defaults(void) { return (SFPanelModel){.capacity=2,.swap_all=true,.selected={false}}; }
bool sf_set_capacity(SFPanelModel *m, size_t i) { if (!m || i>=SF_CAPACITY_COUNT) return false; m->capacity=i; return true; }
bool sf_set_app(SFPanelModel *m,size_t i,bool selected) { if (!m || i>=SF_APP_COUNT) return false; m->selected[i]=selected; return true; }
size_t sf_selected_count(const SFPanelModel *m) { size_t n=0; if (m) for(size_t i=0;i<SF_APP_COUNT;i++) n+=m->selected[i]; return n; }
