import { runtimeRepairDetails } from "./runtime-error.js";

// Presentation of apply results only. Never converts unknown or failed work into success.
export function incompleteApplyDetail(result, t) {
  const parts = [];
  if (result.failed > 0) {
    const ids = (Array.isArray(result.failed_items) ? result.failed_items : [])
      .map((item) => item?.id)
      .filter((id) => id != null)
      .join(",");
    parts.push(
      t("restart.incomplete.patches", {
        failed: String(result.failed),
        ids: ids || "?",
      }),
    );
  }
  const liangshen = result.cmd_flash?.liangshenDetails;
  if (liangshen?.ok === false && Array.isArray(liangshen.files)) {
    for (const row of liangshen.files) {
      if (row.error)
        parts.push(["梁神提示词过滤", row.file, row.error].join(" · "));
    }
  } else if (result.cmd_flash?.ok === false)
    parts.push(
      t("restart.incomplete.flash", {
        entry: String(result.cmd_flash.entry || "unknown"),
      }),
    );
  if (result.host_written === false) parts.push(t("restart.incomplete.host"));
  if (result.hook_restore_failed === true)
    parts.push(t("restart.incomplete.restore"));
  if (
    result.cli_repair?.ok === false &&
    result.cli_repair.notApplicable !== true
  )
    parts.push(
      t("restart.incomplete.runtime"),
      ...runtimeRepairDetails(result.cli_repair),
    );
  return parts.length ? parts.join("；") : t("restart.incomplete.unknown");
}
