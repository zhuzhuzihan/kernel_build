// SPDX-License-Identifier: GPL-2.0-only
/* Minimal Android 11 compatibility hooks for the older OPPO display/oplus set. */
#include <linux/kernel.h>
#include <linux/string.h>
#include "dsi_panel.h"
#include "dsi_defs.h"
#include "oplus_dc_diming.h"

int dsi_panel_tx_cmd_hbm_pre_check(struct dsi_panel *panel,
		enum dsi_cmd_set_type type, const char **prop_map)
{
	return 0;
}

void dsi_panel_tx_cmd_hbm_post_check(struct dsi_panel *panel,
		enum dsi_cmd_set_type type)
{
}

int oplus_display_panel_get_hbm_status(void)
{
	return 0;
}
