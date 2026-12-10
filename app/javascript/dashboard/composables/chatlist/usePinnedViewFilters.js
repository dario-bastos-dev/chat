import wootConstants from 'dashboard/constants/globals';

/**
 * The agent picked every pinned conversation by hand, so the pinned view opens on
 * all of them: every assignee and every status. The chat list is reused across
 * routes, so leaving the view brings back the tab used before and the status the
 * agent saved. Neither change is saved as the agent's preference.
 */
export function usePinnedViewFilters({
  activeAssigneeTab,
  activeStatus,
  conversationType,
  assigneeTabItems,
  statusOutsidePinnedView,
}) {
  const { ALL } = wootConstants.ASSIGNEE_TYPE;
  let wasOnPinnedView = false;
  let tabBeforePinnedView = null;

  const enterPinnedView = () => {
    activeStatus.value = wootConstants.STATUS_TYPE.ALL;

    // Agents without the "All" tab keep theirs, since the list needs an available tab.
    const canSeeAllTab = assigneeTabItems.value.some(item => item.key === ALL);
    if (!canSeeAllTab) return;

    tabBeforePinnedView = activeAssigneeTab.value;
    activeAssigneeTab.value = ALL;
  };

  const leavePinnedView = () => {
    activeStatus.value = statusOutsidePinnedView.value;

    if (tabBeforePinnedView === null) return;

    activeAssigneeTab.value = tabBeforePinnedView;
    tabBeforePinnedView = null;
  };

  const syncPinnedViewFilters = () => {
    const isPinnedView =
      conversationType.value === wootConstants.CONVERSATION_TYPE.PINNED;
    if (isPinnedView === wasOnPinnedView) return;

    wasOnPinnedView = isPinnedView;
    if (isPinnedView) {
      enterPinnedView();
    } else {
      leavePinnedView();
    }
  };

  return { syncPinnedViewFilters };
}
