"""Check the packaged model with a host LiteRT interpreter, using synthetic data."""
import numpy as np
from ai_edge_litert.interpreter import Interpreter
import zipfile

with zipfile.ZipFile('build/TransparencyMirror-debug.apk') as apk:
    blob=apk.read('assets/movenet.tflite')
model=Interpreter(model_content=blob,num_threads=2)
model.allocate_tensors()
input_tensor, = model.get_input_details()
output_tensor, = model.get_output_details()
assert tuple(input_tensor['shape'])==(1,192,192,3) and input_tensor['dtype']==np.uint8
assert tuple(output_tensor['shape'])==(1,1,17,3) and output_tensor['dtype']==np.float32
model.set_tensor(input_tensor['index'],np.zeros(input_tensor['shape'],dtype=np.uint8))
model.invoke()
result=model.get_tensor(output_tensor['index'])
assert np.isfinite(result).all()
print('PASS   RGB uint8 192x192 input, 17 finite keypoints, blank signal',result[0,0,:,2].max())
