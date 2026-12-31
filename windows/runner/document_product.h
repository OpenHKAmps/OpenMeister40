#ifndef RUNNER_DOCUMENT_PRODUCT_H_
#define RUNNER_DOCUMENT_PRODUCT_H_

// This standalone runner has a fixed document policy for its product.
// 40 = Deluxe 40, 36 = GrandMeister 36 Beta, 0 = OpenWMI (no file receiver).
#define OPENMEISTER_DOCUMENT_PRODUCT 40

#if OPENMEISTER_DOCUMENT_PRODUCT != 0 && OPENMEISTER_DOCUMENT_PRODUCT != 36 && \
    OPENMEISTER_DOCUMENT_PRODUCT != 40
#error Unknown OpenMeister document product
#endif

#endif  // RUNNER_DOCUMENT_PRODUCT_H_
