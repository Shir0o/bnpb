import 'package:flutter/material.dart';

import 'skeleton_loader.dart';

class ContactDetailsSkeleton extends StatelessWidget {
  const ContactDetailsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonLoader(
      child: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // Header: avatar, name, location and stage.
                const Row(
                  children: [
                    SkeletonBox(
                      width: 64,
                      height: 64,
                      borderRadius: BorderRadius.all(Radius.circular(20)),
                    ),
                    SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 180, height: 24),
                        SizedBox(height: 8),
                        SkeletonBox(width: 140, height: 14),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Stage selector
                const SkeletonBox(
                  width: double.infinity,
                  height: 148,
                  borderRadius: BorderRadius.all(Radius.circular(18)),
                ),
                const SizedBox(height: 12),

                // Interactions
                const SkeletonBox(
                  width: double.infinity,
                  height: 280,
                  borderRadius: BorderRadius.all(Radius.circular(18)),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
