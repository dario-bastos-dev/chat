import { ref } from 'vue';
import { usePinnedViewAssigneeTab } from '../chatlist/usePinnedViewAssigneeTab';

const ALL_TABS = [{ key: 'me' }, { key: 'unassigned' }, { key: 'all' }];

const setup = ({ tab = 'me', type = '', tabs = ALL_TABS } = {}) => {
  const activeAssigneeTab = ref(tab);
  const conversationType = ref(type);
  const { syncAssigneeTab } = usePinnedViewAssigneeTab({
    activeAssigneeTab,
    conversationType,
    assigneeTabItems: ref(tabs),
  });
  return { activeAssigneeTab, conversationType, syncAssigneeTab };
};

describe('usePinnedViewAssigneeTab', () => {
  it('opens the pinned view on every pinned conversation', () => {
    const { activeAssigneeTab, syncAssigneeTab } = setup({ type: 'pinned' });

    syncAssigneeTab();

    expect(activeAssigneeTab.value).toBe('all');
  });

  it('brings back the previous tab when leaving the pinned view', () => {
    const { activeAssigneeTab, conversationType, syncAssigneeTab } = setup({
      tab: 'unassigned',
      type: 'pinned',
    });
    syncAssigneeTab();

    conversationType.value = 'mention';
    syncAssigneeTab();

    expect(activeAssigneeTab.value).toBe('unassigned');
  });

  it('keeps the tab the agent picks while on the pinned view', () => {
    const { activeAssigneeTab, syncAssigneeTab } = setup({ type: 'pinned' });
    syncAssigneeTab();

    activeAssigneeTab.value = 'me';
    syncAssigneeTab();

    expect(activeAssigneeTab.value).toBe('me');
  });

  it('keeps the tab when the agent cannot see every conversation', () => {
    const { activeAssigneeTab, syncAssigneeTab } = setup({
      type: 'pinned',
      tabs: [{ key: 'me' }],
    });

    syncAssigneeTab();

    expect(activeAssigneeTab.value).toBe('me');
  });

  it('leaves other views untouched', () => {
    const { activeAssigneeTab, syncAssigneeTab } = setup({
      type: 'participating',
    });

    syncAssigneeTab();

    expect(activeAssigneeTab.value).toBe('me');
  });
});
