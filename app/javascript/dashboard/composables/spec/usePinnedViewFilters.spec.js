import { ref } from 'vue';
import { usePinnedViewFilters } from '../chatlist/usePinnedViewFilters';

const ALL_TABS = [{ key: 'me' }, { key: 'unassigned' }, { key: 'all' }];

const setup = ({
  tab = 'me',
  status = 'open',
  savedStatus = 'open',
  type = '',
  tabs = ALL_TABS,
} = {}) => {
  const activeAssigneeTab = ref(tab);
  const activeStatus = ref(status);
  const conversationType = ref(type);
  const { syncPinnedViewFilters } = usePinnedViewFilters({
    activeAssigneeTab,
    activeStatus,
    conversationType,
    assigneeTabItems: ref(tabs),
    statusOutsidePinnedView: ref(savedStatus),
  });
  return {
    activeAssigneeTab,
    activeStatus,
    conversationType,
    syncPinnedViewFilters,
  };
};

describe('usePinnedViewFilters', () => {
  it('opens the pinned view on every pinned conversation in any status', () => {
    const { activeAssigneeTab, activeStatus, syncPinnedViewFilters } = setup({
      type: 'pinned',
    });

    syncPinnedViewFilters();

    expect(activeAssigneeTab.value).toBe('all');
    expect(activeStatus.value).toBe('all');
  });

  it('brings back the previous tab and the saved status when leaving the pinned view', () => {
    const {
      activeAssigneeTab,
      activeStatus,
      conversationType,
      syncPinnedViewFilters,
    } = setup({ tab: 'unassigned', savedStatus: 'pending', type: 'pinned' });
    syncPinnedViewFilters();

    conversationType.value = 'mention';
    syncPinnedViewFilters();

    expect(activeAssigneeTab.value).toBe('unassigned');
    expect(activeStatus.value).toBe('pending');
  });

  it('keeps the filters the agent picks while on the pinned view', () => {
    const { activeAssigneeTab, activeStatus, syncPinnedViewFilters } = setup({
      type: 'pinned',
    });
    syncPinnedViewFilters();

    activeAssigneeTab.value = 'me';
    activeStatus.value = 'resolved';
    syncPinnedViewFilters();

    expect(activeAssigneeTab.value).toBe('me');
    expect(activeStatus.value).toBe('resolved');
  });

  it('keeps the tab but still shows every status when the agent cannot see every conversation', () => {
    const {
      activeAssigneeTab,
      activeStatus,
      conversationType,
      syncPinnedViewFilters,
    } = setup({ type: 'pinned', tabs: [{ key: 'me' }] });

    syncPinnedViewFilters();
    expect(activeAssigneeTab.value).toBe('me');
    expect(activeStatus.value).toBe('all');

    conversationType.value = '';
    syncPinnedViewFilters();
    expect(activeStatus.value).toBe('open');
  });

  it('leaves other views untouched', () => {
    const { activeAssigneeTab, activeStatus, syncPinnedViewFilters } = setup({
      status: 'resolved',
      type: 'participating',
    });

    syncPinnedViewFilters();

    expect(activeAssigneeTab.value).toBe('me');
    expect(activeStatus.value).toBe('resolved');
  });
});
