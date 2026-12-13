import cv2

def click_event(event, x, y, flags, param):
    if event == cv2.EVENT_LBUTTONDOWN:
        print(f"Coordinate: {x},{y}")

# Read from the virtual camera
cap = cv2.VideoCapture(9)
cv2.namedWindow("Mapper")
cv2.setMouseCallback("Mapper", click_event)

print("Click the Top-Left corner of the entrance, then the Bottom-Right corner.")
print("Press 'q' to quit.")

while cap.isOpened():
    ret, frame = cap.read()
    if not ret:
        break
        
    cv2.imshow("Mapper", frame)
    if cv2.waitKey(1) & 0xFF == ord('q'):
        break

cap.release()
cv2.destroyAllWindows()