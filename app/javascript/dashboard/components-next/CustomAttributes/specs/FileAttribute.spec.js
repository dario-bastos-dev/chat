import { mount, flushPromises } from '@vue/test-utils';
import { ref } from 'vue';
import { useAlert } from 'dashboard/composables';
import { useMapGetter } from 'dashboard/composables/store';
import { uploadCustomAttributeFile } from 'dashboard/helper/uploadHelper';
import FileAttribute from '../FileAttribute.vue';

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: vi.fn() }));
vi.mock('dashboard/helper/uploadHelper', () => ({
  uploadCustomAttributeFile: vi.fn(),
}));

const MEGABYTE = 1024 * 1024;

const uploadedFile = {
  file_url: 'https://chat.example.com/rails/active_storage/blobs/abc/rg.pdf',
  file_name: 'rg.pdf',
  file_type: 'application/pdf',
  file_size: 2048,
  blob_id: 'abc',
};

const mountAttribute = (value = '', props = {}) =>
  mount(FileAttribute, {
    props: { attribute: { value }, isEditingView: true, ...props },
  });

const selectFile = async (wrapper, file) => {
  const input = wrapper.find('input[type="file"]');
  Object.defineProperty(input.element, 'files', { value: [file] });
  await input.trigger('change');
  await flushPromises();
};

describe('FileAttribute', () => {
  beforeEach(() => {
    useMapGetter.mockImplementation(getter =>
      getter === 'getCurrentAccountId'
        ? ref(1)
        : ref({ maximumFileUploadSize: 1 })
    );
  });

  it('uploads the selected file and emits its metadata', async () => {
    uploadCustomAttributeFile.mockResolvedValue({
      fileUrl: uploadedFile.file_url,
      blobId: 'abc',
    });
    const wrapper = mountAttribute();
    const file = new File(['content'], 'rg.pdf', { type: 'application/pdf' });

    await selectFile(wrapper, file);

    expect(uploadCustomAttributeFile).toHaveBeenCalledWith(file, 1);
    expect(wrapper.emitted('update')).toEqual([
      [{ ...uploadedFile, file_size: file.size }],
    ]);
  });

  it('rejects a file over the installation upload limit', async () => {
    const wrapper = mountAttribute();
    const file = new File(['x'.repeat(MEGABYTE + 1)], 'big.pdf');

    await selectFile(wrapper, file);

    expect(uploadCustomAttributeFile).not.toHaveBeenCalled();
    expect(useAlert).toHaveBeenCalledWith('CUSTOM_ATTRIBUTES.FILE.SIZE_LIMIT');
    expect(wrapper.emitted('update')).toBeUndefined();
  });

  it('links to a file served from a host without a TLD', () => {
    const fileUrl =
      'http://localhost:3000/rails/active_storage/blobs/abc/rg.pdf';
    const wrapper = mountAttribute({ ...uploadedFile, file_url: fileUrl });

    expect(wrapper.find('a').attributes('href')).toBe(fileUrl);
  });

  it('links to the uploaded file', () => {
    const wrapper = mountAttribute(uploadedFile);

    const link = wrapper.find('a');
    expect(link.attributes('href')).toBe(uploadedFile.file_url);
    expect(link.text()).toBe('rg.pdf');
  });

  it('does not link a value whose URL is not http(s)', () => {
    const wrapper = mountAttribute({
      file_url: 'data:text/html,<script>alert(1)</script>',
      file_name: 'rg.pdf',
    });

    expect(wrapper.find('a').exists()).toBe(false);
    expect(wrapper.text()).toContain('rg.pdf');
  });

  it('does not link a value whose URL cannot be parsed', () => {
    const wrapper = mountAttribute({ file_url: 'rg.pdf', file_name: 'rg.pdf' });

    expect(wrapper.find('a').exists()).toBe(false);
  });
});
