import campaigns from '../campaigns';
import ApiClient from '../ApiClient';

describe('#CampaignAPI', () => {
  it('creates correct instance', () => {
    expect(campaigns).toBeInstanceOf(ApiClient);
    expect(campaigns).toHaveProperty('get');
    expect(campaigns).toHaveProperty('show');
    expect(campaigns).toHaveProperty('create');
    expect(campaigns).toHaveProperty('update');
    expect(campaigns).toHaveProperty('delete');
  });

  describe('API calls', () => {
    const originalAxios = window.axios;
    const axiosMock = { post: vi.fn() };

    beforeEach(() => {
      window.axios = axiosMock;
    });

    afterEach(() => {
      window.axios = originalAxios;
    });

    it('#getAudienceEstimate', () => {
      campaigns.getAudienceEstimate({
        inboxId: 3,
        targetType: 'contacts',
        labelIds: [7],
        stageIds: [12],
        assigneeId: 42,
      });

      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/campaigns/audience_estimate',
        {
          inbox_id: 3,
          target_type: 'contacts',
          label_ids: [7],
          stage_ids: [12],
          assignee_id: 42,
        }
      );
    });
  });
});
