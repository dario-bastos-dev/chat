import { actions } from '../../deals';
import types from '../../../mutation-types';
import DealsAPI from '../../../../api/deals';
import PipelinesAPI from '../../../../api/pipelines';

vi.mock('../../../../api/deals');
vi.mock('../../../../api/pipelines');

const commit = vi.fn();
const state = { filters: {} };

describe('#actions', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    commit.mockClear();
  });

  describe('#get', () => {
    it('sends correct actions if API is success', async () => {
      const deals = [{ id: 1, title: 'Test Deal' }];
      DealsAPI.get.mockResolvedValue({ data: { data: deals } });
      await actions.get({ commit, state });
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isFetching: true,
      });
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS, deals);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isFetching: false,
      });
    });

    it('handles pagination meta', async () => {
      const meta = { current_page: 1, total_pages: 5, total_count: 50 };
      DealsAPI.get.mockResolvedValue({
        data: {
          data: [],
          meta: meta,
        },
      });
      await actions.get({ commit, state });
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_META, meta);
    });
  });

  describe('#create', () => {
    it('sends correct actions if API is success', async () => {
      const deal = { id: 1, title: 'New Deal' };
      DealsAPI.create.mockResolvedValue({ data: deal });
      await actions.create({ commit }, { title: 'New Deal' });
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isCreating: true,
      });
      expect(commit).toHaveBeenCalledWith(types.ADD_DEAL, deal);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isCreating: false,
      });
    });

    it('throws error if API fails', async () => {
      DealsAPI.create.mockRejectedValue({
        response: { data: { message: 'Error' } },
      });
      await expect(actions.create({ commit }, {})).rejects.toThrow('Error');
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isCreating: false,
      });
    });
  });

  describe('#update', () => {
    it('sends correct actions if API is success', async () => {
      const deal = { id: 1, title: 'Updated Deal' };
      DealsAPI.update.mockResolvedValue({ data: deal });
      await actions.update({ commit }, deal);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isUpdating: true,
      });
      expect(commit).toHaveBeenCalledWith(types.EDIT_DEAL, deal);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isUpdating: false,
      });
    });
  });

  describe('#delete', () => {
    it('sends correct actions if API is success', async () => {
      DealsAPI.delete.mockResolvedValue({});
      await actions.delete({ commit }, 1);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isDeleting: true,
      });
      expect(commit).toHaveBeenCalledWith(types.DELETE_DEAL, 1);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isDeleting: false,
      });
    });
  });

  describe('#fetchBoard', () => {
    const boardState = loadedCounts => ({
      board: {
        stages: loadedCounts.map((count, index) => ({
          id: index + 1,
          deals: Array.from({ length: count }, (_, id) => ({ id })),
        })),
      },
    });

    beforeEach(() => {
      PipelinesAPI.board.mockResolvedValue({ data: { stages: [] } });
    });

    it('asks for the first page of every stage on a fresh load', async () => {
      await actions.fetchBoard(
        { commit, state: boardState([45]) },
        { pipelineId: 7, filters: { sort: 'manual' } }
      );

      expect(PipelinesAPI.board).toHaveBeenCalledWith(7, {
        per_stage: 20,
        sort: 'manual',
      });
    });

    // Recarga em tempo real: a coluna que ja carregou mais paginas nao pode
    // voltar para 20 cards e perder a rolagem.
    it('keeps as many pages as the deepest stage already loaded', async () => {
      await actions.fetchBoard(
        { commit, state: boardState([45, 3]) },
        { pipelineId: 7, keepLoaded: true }
      );

      expect(PipelinesAPI.board).toHaveBeenCalledWith(7, { per_stage: 60 });
    });

    it('never asks for more than the server allows per stage', async () => {
      await actions.fetchBoard(
        { commit, state: boardState([140]) },
        { pipelineId: 7, keepLoaded: true }
      );

      expect(PipelinesAPI.board).toHaveBeenCalledWith(7, { per_stage: 100 });
    });
  });

  describe('#move', () => {
    const getters = { getDealById: () => ({ id: 1, stage_id: 1, stage: {} }) };

    it('sends correct actions if API is success', async () => {
      const deal = { id: 1, stage_id: 2 };
      DealsAPI.move.mockResolvedValue({ data: deal });
      await actions.move(
        { commit, getters },
        { id: 1, fromStageId: 1, stageId: 2, sort: 'created_at_desc' }
      );
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isMoving: true,
      });
      expect(commit).toHaveBeenCalledWith(types.EDIT_DEAL, deal);
      expect(commit).toHaveBeenCalledWith(types.SET_DEALS_UI_FLAG, {
        isMoving: false,
      });
    });

    // Fora da ordem manual o board reposiciona o card pela ordenacao.
    it('repositions the card on the board by the current sort', async () => {
      DealsAPI.move.mockResolvedValue({ data: { id: 1, stage_id: 2 } });
      await actions.move(
        { commit, getters },
        { id: 1, fromStageId: 1, stageId: 2, sort: 'created_at_asc' }
      );
      expect(commit).toHaveBeenCalledWith(types.MOVE_DEAL_ON_BOARD, {
        dealId: 1,
        fromStageId: 1,
        toStageId: 2,
        sort: 'created_at_asc',
        previousDealId: null,
      });
    });

    it('sends no neighbours to the API outside the manual order', async () => {
      DealsAPI.move.mockResolvedValue({ data: { id: 1, stage_id: 2 } });
      await actions.move(
        { commit, getters },
        { id: 1, fromStageId: 1, stageId: 2, sort: 'last_activity_at_desc' }
      );
      expect(DealsAPI.move).toHaveBeenCalledWith(1, 2, {
        previousDealId: null,
        nextDealId: null,
      });
    });

    // Na ordem manual o servidor grava a posicao entre os cards vizinhos.
    it('sends the drop neighbours to the API in the manual order', async () => {
      DealsAPI.move.mockResolvedValue({ data: { id: 1, stage_id: 2 } });
      await actions.move(
        { commit, getters },
        {
          id: 1,
          fromStageId: 1,
          stageId: 2,
          sort: 'manual',
          previousDealId: 7,
          nextDealId: 9,
        }
      );
      expect(DealsAPI.move).toHaveBeenCalledWith(1, 2, {
        previousDealId: 7,
        nextDealId: 9,
      });
      expect(commit).toHaveBeenCalledWith(types.MOVE_DEAL_ON_BOARD, {
        dealId: 1,
        fromStageId: 1,
        toStageId: 2,
        sort: 'manual',
        previousDealId: 7,
      });
    });
  });
});
