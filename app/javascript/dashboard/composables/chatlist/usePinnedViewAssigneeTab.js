import wootConstants from 'dashboard/constants/globals';

/**
 * The agent picked every pinned conversation by hand, so the pinned view opens on
 * all of them instead of only the ones assigned to the agent. The chat list is
 * reused across routes, so the tab used before comes back on leaving the view.
 */
export function usePinnedViewAssigneeTab({
  activeAssigneeTab,
  conversationType,
  assigneeTabItems,
}) {
  const { ALL } = wootConstants.ASSIGNEE_TYPE;
  let tabBeforePinnedView = null;

  const syncAssigneeTab = () => {
    const isPinnedView =
      conversationType.value === wootConstants.CONVERSATION_TYPE.PINNED;

    if (isPinnedView && tabBeforePinnedView === null) {
      // Agents without the "All" tab keep theirs, since the list needs an available tab.
      const canSeeAllTab = assigneeTabItems.value.some(
        item => item.key === ALL
      );
      if (!canSeeAllTab) return;

      tabBeforePinnedView = activeAssigneeTab.value;
      activeAssigneeTab.value = ALL;
    } else if (!isPinnedView && tabBeforePinnedView !== null) {
      activeAssigneeTab.value = tabBeforePinnedView;
      tabBeforePinnedView = null;
    }
  };

  return { syncAssigneeTab };
}
