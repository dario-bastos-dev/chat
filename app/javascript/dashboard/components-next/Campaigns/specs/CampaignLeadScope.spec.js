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
});
