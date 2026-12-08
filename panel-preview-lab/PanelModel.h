#ifndef SF_PANEL_MODEL_H
#define SF_PANEL_MODEL_H
#include <stdbool.h>
#include <stddef.h>
#define SF_CAPACITY_COUNT 5
#define SF_APP_COUNT 4
extern const char *const SF_CAPACITY_VALUES[SF_CAPACITY_COUNT];
extern const char *const SF_CAPACITY_LABELS[SF_CAPACITY_COUNT];
extern const char *const SF_APP_IDS[SF_APP_COUNT];
extern const char *const SF_APP_NAMES[SF_APP_COUNT];
typedef struct { size_t capacity; bool swap_all; bool selected[SF_APP_COUNT]; } SFPanelModel;
SFPanelModel sf_defaults(void);
bool sf_set_capacity(SFPanelModel *m, size_t i);
bool sf_set_app(SFPanelModel *m, size_t i, bool selected);
size_t sf_selected_count(const SFPanelModel *m);
#endif
