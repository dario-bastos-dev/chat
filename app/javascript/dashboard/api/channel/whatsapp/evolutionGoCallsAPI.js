/* global axios */
import ApiClient from '../../ApiClient';

class EvolutionGoCallsAPI extends ApiClient {
  constructor() {
    super('evolution_go_calls', { accountScoped: true });
  }

  initiate(conversationId) {
    return axios
      .post(`${this.url}/initiate`, { conversation_id: conversationId })
      .then(r => r.data);
  }

  accept(callId) {
    return axios.post(`${this.url}/${callId}/accept`).then(r => r.data);
  }

  reject(callId) {
    return axios.post(`${this.url}/${callId}/reject`).then(r => r.data);
  }

  answered(callId) {
    return axios.post(`${this.url}/${callId}/answered`).then(r => r.data);
  }

  heartbeat(callId) {
    return axios.post(`${this.url}/${callId}/heartbeat`);
  }

  terminate(callId, endReason) {
    return axios
      .post(`${this.url}/${callId}/terminate`, { end_reason: endReason })
      .then(r => r.data);
  }

  uploadRecording(callId, blob, filename) {
    const formData = new FormData();
    formData.append('recording', blob, filename);
    return axios
      .post(`${this.url}/${callId}/upload_recording`, formData)
      .then(r => r.data);
  }
}

export default new EvolutionGoCallsAPI();
