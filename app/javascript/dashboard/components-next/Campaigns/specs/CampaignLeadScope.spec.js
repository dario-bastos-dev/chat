import { mount } from '@vue/test-utils';
import CampaignLeadScope from '../CampaignLeadScope.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, { name } = {}) => (name ? `${key} ${name}` : key),
  }),
}));

describe('CampaignLeadScope', () => {
  it('shows the selected scope and emits the other one when it is picked', async () => {
    const wrapper = mount(CampaignLeadScope, { props: { modelValue: 'own' } });

    expect(wrapper.find('input[value="own"]').element.checked).toBe(true);
    await wrapper.find('input[value="all"]').setValue();

    expect(wrapper.emitted('update:modelValue')).toEqual([['all']]);
  });

  it('speaks of the own leads when the campaign has no other owner', () => {
    const wrapper = mount(CampaignLeadScope, { props: { modelValue: 'own' } });

    expect(wrapper.text()).toContain('CAMPAIGN.LEAD_SCOPE.OWN');
    expect(wrapper.text()).toContain('CAMPAIGN.LEAD_SCOPE.HINT');
    expect(wrapper.text()).not.toContain('OWNED_BY');
  });

  it('names the agent when the leads belong to someone else', () => {
    const wrapper = mount(CampaignLeadScope, {
      props: { modelValue: 'own', ownerName: 'Ana' },
    });

    expect(wrapper.text()).toContain('CAMPAIGN.LEAD_SCOPE.OWNED_BY Ana');
    expect(wrapper.text()).toContain('CAMPAIGN.LEAD_SCOPE.OWNED_BY_HINT Ana');
  });
});
