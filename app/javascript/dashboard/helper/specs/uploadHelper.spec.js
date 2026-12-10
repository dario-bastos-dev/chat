import axios from 'axios';
import {
  uploadCustomAttributeFile,
  uploadExternalImage,
  uploadFile,
} from '../uploadHelper';

global.axios = axios;
vi.mock('axios');

describe('Upload Helpers', () => {
  afterEach(() => {
    axios.post.mockReset();
  });

  describe('uploadCustomAttributeFile', () => {
    it('posts the file to the custom attribute files endpoint', async () => {
      const mockFile = new File(['document'], 'rg.pdf', {
        type: 'application/pdf',
      });
      axios.post.mockResolvedValueOnce({
        data: { file_url: 'https://example.com/rg.pdf', blob_id: 'blob123' },
      });

      const result = await uploadCustomAttributeFile(mockFile, '1602');

      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/accounts/1602/custom_attribute_files',
        expect.any(FormData),
        { headers: { 'Content-Type': 'multipart/form-data' } }
      );
      expect(axios.post.mock.calls[0][1].get('attachment')).toBe(mockFile);
      expect(result).toEqual({
        fileUrl: 'https://example.com/rg.pdf',
        blobId: 'blob123',
      });
    });
  });

  describe('uploadFile', () => {
    it('should send a POST request with correct data', async () => {
      const mockFile = new File(['dummy content'], 'example.png', {
        type: 'image/png',
      });
      const mockResponse = {
        data: {
          file_url: 'https://example.com/fileUrl',
          blob_key: 'blobKey123',
          blob_id: 'blobId456',
        },
      };

      axios.post.mockResolvedValueOnce(mockResponse);

      const result = await uploadFile(mockFile, '1602');

      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/accounts/1602/upload',
        expect.any(FormData),
        {
          headers: { 'Content-Type': 'multipart/form-data' },
          onUploadProgress: expect.any(Function),
        }
      );

      expect(result).toEqual({
        fileUrl: 'https://example.com/fileUrl',
        blobKey: 'blobKey123',
        blobId: 'blobId456',
      });
    });

    it('should handle errors', async () => {
      const mockFile = new File(['dummy content'], 'example.png', {
        type: 'image/png',
      });
      const mockError = new Error('Failed to upload');

      axios.post.mockRejectedValueOnce(mockError);

      await expect(uploadFile(mockFile)).rejects.toThrow('Failed to upload');
    });
  });

  describe('uploadExternalImage', () => {
    it('should send a POST request with correct data', async () => {
      const mockUrl = 'https://example.com/image.jpg';
      const mockResponse = {
        data: {
          file_url: 'https://example.com/fileUrl',
          blob_key: 'blobKey123',
          blob_id: 'blobId456',
        },
      };

      axios.post.mockResolvedValueOnce(mockResponse);

      const result = await uploadExternalImage(mockUrl, '1602');

      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/accounts/1602/upload',
        { external_url: mockUrl },
        { headers: { 'Content-Type': 'application/json' } }
      );

      expect(result).toEqual({
        fileUrl: 'https://example.com/fileUrl',
        blobKey: 'blobKey123',
        blobId: 'blobId456',
      });
    });

    it('should handle errors', async () => {
      const mockUrl = 'https://example.com/image.jpg';
      const mockError = new Error('Failed to upload');

      axios.post.mockRejectedValueOnce(mockError);

      await expect(uploadExternalImage(mockUrl)).rejects.toThrow(
        'Failed to upload'
      );
    });
  });
});
